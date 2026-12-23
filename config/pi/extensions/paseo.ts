/**
 * paseo: 端末で開いている pi を、スマホの Paseo のアプリからも同じまま操作できるようにする。
 *
 * Paseo は `pi --mode rpc --session <ファイル>` を起動する。そのままでは同じ会話を 2 つの pi が書き、食い違う。
 * そこで端末の pi は ~/.pi/agent/live/<セッション>.sock（Windows は名前付きパイプ）で待ち、Paseo から呼ばれる bin/pi-paseo が、開いている会話ならここへつなぐ。
 * 逆に、Paseo が起動した pi の会話を端末で開くと、そちらは手が空いていれば終わって、端末の pi に譲る。
 *
 * - 話すのは pi の RPC のうち Paseo が使う分だけ。確認と質問は両方に出し、先に答えた方を使う
 * - Paseo が渡す拡張（発言の番号などを知らせる）は、画面に出ないよう、通知を Paseo だけに送る別の pi を渡して動かす
 * - /paseo: 今の会話をアプリに出す。daemon の起動と、pi-paseo を使う設定も済ませる
 * - ソケットは本人だけが開ける場所に置く（Windows のパイプは、同じ PC のほかのユーザーから名前が見える）。本人の権限で動くものは tmux でも pi に入力できるので、危険は増えない
 */
import { randomUUID } from "node:crypto";
import { chmodSync, mkdirSync, readFileSync, realpathSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { connect, createServer, type Server, type Socket } from "node:net";
import { homedir } from "node:os";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import { type ExtensionAPI, type ExtensionCommandContext, type ExtensionContext, getAgentDir } from "@earendil-works/pi-coding-agent";
import { gitBash, WIN } from "./guard.ts";

type Json = Record<string, any>;
type Handler = (event: any, ctx: any) => unknown;
interface Client {
	send(o: Json): void; // すぐ送る（要求への返事）
	event(o: Json): void; // Paseo が聞き始めてから、順に送る
	open(): void;
	on: Map<string, Handler[]>;
	commands: Map<string, (args: string, ctx: any) => unknown>;
	ctx(ctx: ExtensionContext): any;
}
interface Question { question: string; multiSelect: boolean; options: { label: string; description: string }[] }

export default function paseo(pi: ExtensionAPI) {
	const clients = new Set<Client>(), sockets = new Set<Socket>();
	const pending = new Map<string, { request: Json; answer(r: Json): void }>(); // Paseo の答えを待っている確認
	const running = new Map<string, Json>(); // 実行中のツール
	let ctx: ExtensionContext | undefined, server: Server | undefined, path = "";
	let commandCtx: ExtensionCommandContext | undefined; // 巻き戻しは、コマンドに渡される ctx でしかできない
	let compacting = false;
	const cast = (o: Json) => { for (const c of clients) c.event(o); };

	/** Paseo に聞く。答えが来るか、端末で答えて signal が止まるまで待つ */
	const ask = (request: Json, signal: AbortSignal) => new Promise<Json | undefined>((done) => {
		if (signal.aborted) return done(undefined);
		const id = randomUUID(), full = { type: "extension_ui_request", id, ...request };
		const end = (r?: Json) => { pending.delete(id); done(r); };
		pending.set(id, { request: full, answer: end });
		signal.addEventListener("abort", () => end(), { once: true });
		cast(full);
	});

	/** ctx.ui はすべての拡張で同じものなので、確認の関数を差し替えれば、どの拡張の確認も両方に出る */
	function mirror(ui: any) {
		const both = (method: string, body: (args: any[]) => Json, read: (r: Json) => unknown) => {
			const local = ui[method];
			ui[method] = async (...args: any[]) => {
				const n = 2, stop = new AbortController();
				const opts = args[n] ?? {};
				args[n] = { ...opts, signal: opts.signal ? AbortSignal.any([opts.signal, stop.signal]) : stop.signal };
				try {
					return await Promise.race([
						local(...args),
						ask({ method, title: args[0], ...body(args) }, args[n].signal).then((r) => (r ? read(r) : new Promise(() => {}))),
					]);
				} finally { stop.abort(); } // 答えなかった方を閉じる
			};
		};
		both("confirm", (a) => ({ message: a[1] }), (r) => r.confirmed === true);
		both("select", (a) => ({ options: a[1] }), (r) => (r.cancelled ? undefined : r.value));
		both("input", (a) => ({ placeholder: a[1] }), (r) => (r.cancelled ? undefined : r.value));
		const notify = ui.notify;
		ui.notify = (message: string, notifyType?: string) => {
			cast({ type: "extension_ui_request", id: randomUUID(), method: "notify", message, notifyType });
			notify(message, notifyType);
		};
	}

	// ask_user_question は端末では独自の画面なので、package が用意している「外から答える」イベントを使う
	const asking = new Map<string, AbortController>();
	pi.events.on("rpiv:ask-user:blocked", (e: any) => { if (!e.active) asking.get(e.toolCallId)?.abort(); });
	pi.events.on("rpiv:ask-user:prompt", async (e: any) => {
		if (ctx?.mode !== "tui") return;
		const { toolCallId, questions } = e as { toolCallId: string; questions: Question[] };
		const stop = new AbortController(), answers: Json[] = [];
		asking.set(toolCallId, stop);
		for (const [questionIndex, q] of questions.entries()) {
			const lines = q.options.map((o, i) => `${i + 1}. ${o.label} — ${o.description}`), other = `${lines.length + 1}. Type something.`;
			let r = await ask(q.multiSelect ? { method: "input", title: `${q.question}（番号を , で区切る）\n\n${lines.join("\n")}` } : { method: "select", title: q.question, options: [...lines, other] }, stop.signal);
			if (r?.value === other) r = await ask({ method: "input", title: q.question }, stop.signal);
			if (!r) return void asking.delete(toolCallId); // 端末で答えた
			const text = String(r.value ?? "").trim();
			if (r.cancelled || !text) { pi.events.emit("rpiv:ask-user:answer", { toolCallId, cancel: true }); break; }
			const picked = q.multiSelect && /^\d+(\s*[,、]\s*\d+)*$/.test(text) ? text.split(/[,、]/).map((n) => Number(n) - 1) : [lines.indexOf(text)];
			answers.push({ questionIndex, ...(picked.every((i) => i >= 0 && i < lines.length) ? { optionIndexes: picked } : { text }) });
		}
		asking.delete(toolCallId);
		if (answers.length === questions.length) pi.events.emit("rpiv:ask-user:answer", { toolCallId, answers });
	});

	/** Paseo の拡張を、この接続だけの pi で動かす。ツールや MCP は端末の会話に足さない */
	async function load(client: Client, files: string[]) {
		const own: Json = {
			on: (name: string, h: Handler) => void client.on.set(name, [...(client.on.get(name) ?? []), h]),
			registerCommand: (name: string, o: { handler: any }) => void client.commands.set(name, o.handler),
			registerTool() {},
			registerMcpServer() {},
		};
		const proxy = new Proxy(pi, { get: (t, k) => own[k as string] ?? Reflect.get(t, k) });
		for (const f of files) await (await import(pathToFileURL(f).href)).default(proxy);
	}
	async function fire(name: string, event: Json, now: ExtensionContext) {
		for (const c of clients) for (const h of c.on.get(name) ?? []) await h(event, c.ctx(now));
	}

	function stats(now: ExtensionContext) {
		const tokens = { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 };
		let cost = 0;
		for (const e of now.sessionManager.getEntries()) {
			if (e.type !== "message" || e.message.role !== "assistant") continue;
			const u = e.message.usage;
			tokens.input += u.input; tokens.output += u.output; tokens.cacheRead += u.cacheRead; tokens.cacheWrite += u.cacheWrite;
			tokens.total += u.input + u.output + u.cacheRead + u.cacheWrite;
			cost += u.cost.total;
		}
		return { tokens, cost, contextUsage: now.getContextUsage() };
	}

	async function run(client: Client, now: ExtensionContext, c: Json): Promise<unknown> {
		const said = () => (c.images?.length ? [{ type: "text" as const, text: c.message }, ...c.images] : c.message);
		switch (c.type) {
			case "prompt": {
				const [, name, args] = /^\/(\S+)\s*([^]*)$/.exec(c.message) ?? [];
				const own = name && client.commands.get(name);
				if (own && !commandCtx) {
					pi.sendUserMessage("/paseo ctx", { deliverAs: "followUp", expandPromptTemplates: true });
					for (let i = 0; i < 40 && !commandCtx; i++) await new Promise((ok) => setTimeout(ok, 50));
				}
				if (own) { await own(args, client.ctx(commandCtx ?? now)); return { disposition: "handled" }; }
				const command = name && pi.getCommands().some((x) => x.source === "extension" && x.name === name);
				const disposition = command ? "handled" : now.isIdle() ? "started" : "queued";
				pi.sendUserMessage(said(), { deliverAs: c.streamingBehavior ?? "followUp", expandPromptTemplates: true });
				return { disposition };
			}
			case "steer":
			case "follow_up":
				pi.sendUserMessage(said(), { deliverAs: c.type === "steer" ? "steer" : "followUp", expandPromptTemplates: true });
				return { disposition: "queued" };
			case "abort":
				now.abort();
				while (!now.isIdle()) await new Promise((ok) => setTimeout(ok, 50));
				return;
			case "clear_queue": return { steering: [], followUp: [] }; // 拡張からは消せない。待っている発言は、止めた後に送られる
			case "compact": return new Promise((ok, ng) => now.compact({ customInstructions: c.customInstructions, onComplete: ok, onError: ng }));
			case "get_state": return {
				model: now.model, thinkingLevel: pi.getThinkingLevel(), isStreaming: !now.isIdle(), isCompacting: compacting,
				sessionFile: now.sessionManager.getSessionFile(), sessionId: now.sessionManager.getSessionId(), sessionName: pi.getSessionName(),
				autoCompactionEnabled: true, messageCount: now.sessionManager.getEntries().filter((e) => e.type === "message").length, pendingMessageCount: now.hasPendingMessages() ? 1 : 0,
			};
			case "get_available_models": return { models: now.modelRegistry.getAvailable() };
			case "set_model": {
				const model = now.modelRegistry.getAvailable().find((m) => m.provider === c.provider && m.id === c.modelId);
				if (!model || !(await pi.setModel(model))) throw new Error(`使えないモデル: ${c.provider}/${c.modelId}`);
				return model;
			}
			case "set_thinking_level": return void pi.setThinkingLevel(c.level);
			case "get_session_stats": return stats(now);
			case "get_commands": return { commands: pi.getCommands() };
			default: throw new Error(`端末で開いている pi には使えない操作: ${c.type}`);
		}
	}

	function accept(socket: Socket) {
		if (ctx?.mode !== "tui") { // Paseo が起動した pi
			socket.on("error", () => {}).on("data", (d) => {
				if (`${d}`.includes('"yield"') && ctx?.isIdle() && !ctx.hasPendingMessages()) ctx.shutdown();
				else socket.destroy();
			});
			return;
		}
		let held: Json[] | undefined = []; // Paseo はつないだ直後の出来事を聞き逃すので、聞き始めるまでためる
		const client: Client = {
			send: (o) => void socket.write(`${JSON.stringify(o)}\n`),
			event: (o) => void (held ? held.push(o) : client.send(o)),
			open() {
				const all = held ?? [];
				held = undefined;
				for (const o of all) if (!["confirm", "select", "input"].includes(o.method) || pending.has(o.id)) client.send(o);
			},
			on: new Map(),
			commands: new Map(),
			ctx: (now) => {
				const ui = { ...now.ui, notify: (message: string, notifyType?: string) => client.event({ type: "extension_ui_request", id: randomUUID(), method: "notify", message, notifyType }) };
				return new Proxy(now, { get: (t, k) => (k === "ui" ? ui : Reflect.get(t, k)) });
			},
		};
		sockets.add(socket);
		socket.on("error", () => {}).on("close", () => { clients.delete(client); sockets.delete(socket); });
		const receive = async (line: string) => {
			let c: Json;
			try { c = JSON.parse(line); } catch { return; }
			if (c.type === "extension_ui_response") return pending.get(c.id)?.answer(c);
			const now = ctx;
			if (!now) return;
			try {
				if (c.type === "attach") {
					// 拡張が読めなくても、つなぐ。つながないと、Paseo が別の pi で同じ会話を始める
					await load(client, c.extensions ?? []).catch((e) => now.ui.notify(`Paseo の拡張を読めない（アプリの巻き戻しなどが使えない）: ${e}`, "warning"));
					if (socket.destroyed) return; // 読んでいる間に切れた
					client.send({ type: "attached" });
					// 作業の途中なら、今の状態から伝える
					if (!now.isIdle()) for (const type of ["agent_start", "turn_start"]) client.event({ type });
					for (const e of running.values()) client.event(e);
					for (const p of pending.values()) client.event(p.request);
					clients.add(client);
					return void setTimeout(() => held && client.open(), 1500);
				}
				if (held && !/^[gs]et_/.test(c.type)) client.open();
				client.send({ type: "response", id: c.id, command: c.type, success: true, data: await run(client, now, c) });
			} catch (e) {
				client.send({ type: "response", id: c.id, command: c.type, success: false, error: e instanceof Error ? e.message : String(e) });
			}
		};
		// node:readline は U+2028 でも行を分け、それを含む発言を壊すので使わない
		let rest = "";
		socket.setEncoding("utf8").on("data", (d) => {
			const all = (rest + d).split("\n");
			rest = all.pop() ?? "";
			for (const line of all) void receive(line);
		});
	}

	pi.on("session_start", async (_event, now) => {
		if (now.mode !== "tui" && now.mode !== "rpc") return; // サブエージェントと pi -p
		if (!now.sessionManager.getSessionFile()) return;
		ctx = now;
		if (now.mode === "tui") mirror(now.ui);
		const dir = join(getAgentDir(), "live");
		mkdirSync(dir, { recursive: true, mode: 0o700 });
		chmodSync(dir, 0o700);
		const name = now.sessionManager.getSessionId().slice(-12);
		path = WIN ? `\\\\.\\pipe\\pi-${name}` : join(dir, `${name}.sock`); // bin/pi-paseo と同じ名前
		const taken = await new Promise<boolean>((done) => {
			const s = connect(path).on("error", () => done(false)); // 待っている pi はいない
			s.on("connect", () => {
				if (now.mode === "tui") s.write('{"type":"yield"}\n');
				else done(true);
			}).on("close", () => connect(path).on("connect", () => done(true)).on("error", () => done(false)));
			setTimeout(() => done(true), 5000).unref();
		});
		if (taken) {
			path = "";
			if (now.mode === "tui") now.ui.notify("この会話は別の pi が開いている（別の端末か、Paseo のアプリで作業中）。両方で続けると食い違うので、向こうが終わってから開き直す", "warning");
			return;
		}
		if (!WIN) rmSync(path, { force: true }); // 落ちた pi が残したもの
		server = createServer(accept).on("error", (e) => now.ui.notify(`Paseo から操作できない: ${e.message}`, "warning")).listen(path);
		server.unref();
	});
	pi.on("session_shutdown", async (_event, now) => {
		ctx = commandCtx = undefined; // ここから届いた発言は受け取らない（pi-paseo が、次につなぐ pi へ送り直す）
		// 終わりかけに始まった作業を止め、会話に書き終えてから切る。先に切ると、次の pi と同時に書いてしまう
		if (clients.size && !now.isIdle()) now.abort();
		for (let i = 0; i < 60 && clients.size && !now.isIdle(); i++) await new Promise((ok) => setTimeout(ok, 50));
		server?.close(); // ソケットのファイルも消える
		for (const s of sockets) s.destroy();
		server = undefined;
	});

	// Paseo の拡張 → イベントの順に送る（本物の RPC と同じ）
	const forward = (name: any, make: (e: any) => Json | undefined = (e) => e) =>
		pi.on(name, async (event: any, now: ExtensionContext) => {
			if (name === "tool_execution_start") running.set(event.toolCallId, event);
			if (name === "tool_execution_end") running.delete(event.toolCallId);
			if (!clients.size) return;
			await fire(name, event, now);
			const o = make(event);
			if (o) cast(o);
		});
	for (const name of ["agent_start", "turn_start", "message_start", "message_end", "tool_execution_start", "tool_execution_update", "tool_execution_end", "agent_settled"]) forward(name);
	forward("message_update", ({ type, assistantMessageEvent: { partial: _, ...assistantMessageEvent } }) => ({ type, assistantMessageEvent }));
	forward("agent_end", (e) => ({ ...e, willRetry: false })); // 値があれば、Paseo は agent_settled まで待つ
	forward("turn_end", () => undefined);
	forward("thinking_level_select", (e) => ({ type: "thinking_level_changed", level: e.level }));
	pi.on("session_before_compact", (e) => { compacting = true; cast({ type: "compaction_start", reason: e.reason }); });
	pi.on("session_compact", () => { compacting = false; cast({ type: "compaction_end" }); });
	pi.on("session_compact_failed", (e) => { compacting = false; cast({ type: "compaction_end", aborted: e.aborted, errorMessage: e.errorMessage }); });

	pi.registerCommand("paseo", {
		description: "この会話を Paseo のアプリに出し、スマホからも続けられるようにする",
		handler: async (args, now) => {
			commandCtx = now;
			if (args === "ctx") return; // Paseo の巻き戻しに使う ctx を得るため、この拡張が自分で呼ぶ
			const file = now.sessionManager.getSessionFile();
			if (!server || !file) return now.ui.notify("この会話は Paseo に出せない（保存しないセッションか、別の pi が開いている）", "warning");
			const run = async (...a: string[]) => {
				// Windows の paseo は .cmd で、直接は起動できない。npm が並べて置く sh 用の方を Git Bash で動かす
				const r = await pi.exec(...((WIN ? [gitBash(), ["-c", 'exec paseo "$@"', "paseo", ...a]] : ["paseo", a]) as [string, string[]]), { timeout: 60_000 }).catch((e) => ({ code: 1, stdout: "", stderr: String(e) }));
				if (r.code !== 0) throw new Error((r.stderr || r.stdout).trim() || "paseo が無い（入れ方は config/pi/README.md）");
				return r.stdout;
			};
			try {
				await run("daemon", "start"); // 動いていれば何もしない
				// paseo daemon config は API キーを [redacted] と伏せて返す。それを書き戻すとキーが消えるので、ファイルを直接読み書きする
				const home = (process.env.PASEO_HOME?.trim() || "~/.paseo").replace(/^~(?=[\\/]|$)/, () => homedir());
				const saved = realpathSync(join(home, "config.json")); // リンクなら実体の方を書き換える
				const config = JSON.parse(readFileSync(saved, "utf8"));
				config.agents ??= {};
				const providers = (config.agents.providers ??= {});
				if (!providers.pi?.command) { // Paseo が pi の代わりに、端末の pi につなぐ pi-paseo を起動するようにする
					providers.pi = { ...providers.pi, command: [...(WIN ? ["node"] : []), join(homedir(), ".local/bin/pi-paseo")] };
					writeFileSync(`${saved}.pi`, `${JSON.stringify(config, null, 2)}\n`, { mode: 0o600 });
					renameSync(`${saved}.pi`, saved);
					await run("reload");
				}
				await run("import", "--provider", "pi", "--cwd", now.cwd, file).catch((e) => { if (!/already imported/.test(e.message)) throw e; });
				const first = config.daemon?.relay?.enabled ? "" : "。スマホをまだ登録していなければ、別の端末で paseo daemon pair --relay を実行する";
				now.ui.notify(`Paseo のアプリに出した。どちらからでも続けられる${first}`, "info");
			} catch (e) {
				now.ui.notify(`Paseo に出せない（1 度もやり取りしていない会話は出せない）: ${e instanceof Error ? e.message : e}`, "warning");
			}
		},
	});
}
