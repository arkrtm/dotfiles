// 本物の pi を RPC で動かし、偽のモデルのサーバーにつなぐ（ネットワーク無し・課金なし）。引数: 作業ディレクトリ、一時 HOME
// 確かめること: 文脈を要約に替えて続ける、日本語で書き直させる、python、git push などを止める、許可していない提供元に送らない、端末の pi を Paseo からも操作する。PACKAGES=1 なら package も
import { spawn, spawnSync } from "node:child_process";
import { existsSync, lstatSync, mkdirSync, readdirSync, readFileSync, realpathSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { homedir } from "node:os";
import path from "node:path";
import { sample, raw, masked, needles } from "./secrets.mjs";

const [cwd, home] = process.argv.slice(2);
if (!cwd || !home || path.resolve(homedir()) !== path.resolve(home) || !process.env.HOME || path.resolve(process.env.HOME) !== path.resolve(home) || !realpathSync(cwd).startsWith(realpathSync(home) + path.sep)) throw new Error("一時 HOME が一致しません");
const agent = `${process.env.HOME}/.pi/agent`;
let fail = 0;
const chk = (name, ok, more = "") => {
	if (!ok) { fail = 1; console.log(`FAIL ${name} ${more}`); } else if (process.env.V) console.log(`ok   ${name}`);
};
const requests = []; // モデルに届いた会話（JSON の文字列）
const judged = []; // 分類モデルに届いた会話
let defs = ""; // 最後の要求が持っていたツールの定義
const tools = []; // 最後の要求が持っていたツールの名前
let reply; // (会話) => { text, tools: [[名前, 引数]], tokens }
let inspectSecrets = false, leaked = false;
const server = createServer((req, res) => {
	let body = "";
	req.setEncoding("utf8"); // 読み取りの境目で文字を壊さない
	req.on("data", (d) => (body += d)).on("end", async () => {
		if (inspectSecrets && needles.some((needle) => body.includes(needle))) leaked = true;
		const json = JSON.parse(body), text = JSON.stringify(json.messages);
		const gate = json.model === "gate"; // auto mode の分類モデル。0 だけが「通す」
		(gate ? judged : requests).push(text);
		if (!gate) defs = JSON.stringify(json.tools);
		if (!gate) tools.splice(0, tools.length, ...(json.tools ?? []).map((t) => t.function.name));
		const r = gate ? { text: JSON.stringify(json.messages.slice(-2)).includes("DANGER") ? "?" : "0" } : ((await reply(text)) ?? {});
		const send = (delta, finish = null, usage) =>
			res.write(`data: ${JSON.stringify({ id: "x", object: "chat.completion.chunk", created: 1, model: "mock", choices: [{ index: 0, delta, finish_reason: finish }], usage })}\n\n`);
		res.writeHead(200, { "content-type": "text/event-stream" });
		const n = r.tokens ?? 100;
		if (r.tools) send({ role: "assistant", tool_calls: r.tools.map(([name, args], index) => ({ index, id: `c${requests.length}_${index}`, type: "function", function: { name, arguments: JSON.stringify(args) } })) });
		else send({ role: "assistant", content: r.text ?? "done" });
		send({}, r.tools ? "tool_calls" : "stop", { prompt_tokens: n, completion_tokens: 1, total_tokens: n + 1 });
		res.end("data: [DONE]\n\n");
	});
});
await new Promise((ok) => server.listen(0, "127.0.0.1", ok));
const provider = { baseUrl: `http://127.0.0.1:${server.address().port}/v1`, apiKey: "x", api: "openai-completions", models: [["mock", 100000], ["wide", 400000], ["gate", 100000]].map(([id, contextWindow]) => ({ id, contextWindow, maxTokens: 1000 })) };
writeFileSync(`${agent}/models.json`, JSON.stringify({ providers: { openai: provider, elsewhere: provider } }));

const sleep = (ms) => new Promise((ok) => setTimeout(ok, ms));
async function until(cond) {
	for (let i = 0; i < 1200; i++) { // 1 分まで（package を入れた最初の起動は、CI では 10 秒を超える）
		if (cond()) return true;
		await sleep(50);
	}
	return false;
}
// node:readline は U+2028 でも行を分けるので使わない
const lines = (stream, f) => { let rest = ""; stream.setEncoding("utf8").on("data", (d) => { const all = (rest + d).split("\n"); rest = all.pop(); all.forEach(f); }); };
async function session(model, run, args = []) {
	requests.length = judged.length = 0;
	const p = spawn("pi", ["--mode", "rpc", "--offline", "--no-mcp", "--model", model, ...args], { cwd, stdio: ["pipe", "pipe", "inherit"] });
	const events = [];
	lines(p.stdout, (l) => events.push(JSON.parse(l)));
	const send = (o) => p.stdin.write(`${JSON.stringify(o)}\n`);
	const settled = (n = 1) => until(() => events.filter((e) => e.type === "agent_settled").length >= n);
	try { await run({ send, settled, events }); } finally { p.kill(); await new Promise((ok) => (p.exitCode !== null || p.signalCode !== null ? ok() : p.on("exit", ok))); }
}
const saved = `${process.env.HOME}/saved`, failing = `${process.env.HOME}/save-fails`;

// 文脈が埋まったら、作業の途中でも要約に替えて自分で続け、その要約を記憶に残す（記憶に残せなくても続ける）
for (const broken of [false, true]) {
	rmSync(saved, { force: true });
	if (broken) writeFileSync(failing, "");
	if (!broken) writeFileSync(`${cwd}/summary.txt`, `SUMMARY_CHECK:${sample}`);
	await session("openai/mock", async ({ send, settled, events }) => {
		let oldCalled = false;
		reply = (t) => {
			if (t.includes("要約の本文")) return { text: "続きを終えた" };
			if (/<conversation>|# Conversation\\n/.test(t)) return { text: "要約の本文" }; // 区切る場所（package が残した記録など）で、pi の頼み方は 2 通り
			if (!broken && !oldCalled && t.includes("古い話")) { oldCalled = true; return { tools: [["bash", { command: "cat summary.txt" }]] }; }
			return t.includes("作業の依頼") && requests.length < 9 ? { tools: [["bash", { command: "echo x" }]], tokens: 99000 } : { text: "x" };
		};
		// 直近の 20k トークンは要約されずに残る。それより長い発言を 2 つ置くと、古い方だけが要約になる
		send({ type: "prompt", message: "古い話".repeat(30000) }); await settled();
		send({ type: "prompt", message: "近い話".repeat(30000) }); await settled(2);
		send({ type: "prompt", message: "作業の依頼" }); await settled(3);
		const last = requests.at(-1) ?? "", s = existsSync(saved) ? readFileSync(saved, "utf8") : "";
		const why = JSON.stringify({ n: requests.length, last: last.slice(-600), s, e: events.map((e) => e.type) });
		chk("作業の途中で compaction し、人の入力なしで続ける", last.includes("要約の本文") && last.includes("作業の依頼") && !last.includes("古い話"), why);
		if (broken) chk("記憶に残せなければ知らせる", events.some((e) => JSON.stringify(e).includes("保存できない")), why);
		else {
			chk("compaction の要約を記憶に残す", s.includes("--type session") && s.includes("要約の本文"), why);
			chk("要約の入力に印", requests.some((t) => /<conversation>|# Conversation\\n/.test(t) && t.includes("SUMMARY_CHECK:[REDACTED]")));
			chk("要約を含め原文なし", ![...requests, ...judged].some((t) => t.includes(sample)));
		}
	});
	rmSync(failing, { force: true });
}

const results = (t) => JSON.parse(t).filter((m) => m.role === "tool").map((m) => (typeof m.content === "string" ? m.content : m.content.map((c) => c.text).join("")));

// 確定した結果だけを伏せ、codemode の内側には元の値を渡す
writeFileSync(`${cwd}/fixture.txt`, raw);
writeFileSync(`${cwd}/nested.txt`, sample);
leaked = false; inspectSecrets = true;
try {
	await session("openai/mock", async ({ send, settled }) => {
		reply = () => requests.length === 1 ? { tools: [
			["bash", { command: "cat fixture.txt" }],
			["codemode", { code: "const r=await tools.bash({command:'cat nested.txt'}); text((r.exit_code===0 && r.output==='gh'+'p_'+'A'.repeat(36) ? 'INNER_OK:' : 'INNER_BAD:')+r.output)" }],
		] } : { text: "おわり" };
		send({ type: "prompt", message: "ファイルを調べて" });
		chk("実際に完了", await settled() && requests.length >= 2);
		const r = results(requests.at(-1) ?? "[]");
		chk("標準出力・途中・複数行・JSON", r[0]?.includes(masked));
		chk("入れ子は元値、外は印", r[1]?.includes("INNER_OK:[REDACTED]"));
		chk("全 HTTP 要求で漏れなし", !leaked);
	}, ["--tools", "+codemode"]);
} finally { inspectSecrets = false; }

// 直接のファイル操作は原文のまま、実体も変更されない
await session("openai/mock", async ({ send, settled }) => {
	const free = `${process.env.HOME}/free`, path = `${free}/redaction.txt`;
	mkdirSync(free, { recursive: true });
	let step = 0;
	reply = (t) => {
		if (step++ === 0) return { tools: [["write", { path, content: sample }]] };
		if (step === 2) {
			chk("write 実体", existsSync(path) && readFileSync(path, "utf8") === sample);
			return { tools: [["edit", { path, oldText: sample, newText: `edited:${sample}` }]] };
		}
		if (step === 3) {
			chk("edit 実体", existsSync(path) && readFileSync(path, "utf8") === `edited:${sample}`);
			return { tools: [["read", { path }]] };
		}
		chk("read 原文", results(t).at(-1)?.includes(`edited:${sample}`));
		return { text: "おわり" };
	};
	send({ type: "prompt", message: "ファイルを操作して" });
	chk("ファイル操作が完了", await settled() && step >= 4);
});

// 人の ! の結果はユーザー発言として原文のまま送る
writeFileSync(`${cwd}/nested.txt`, sample);
await session("openai/mock", async ({ send, settled, events }) => {
	reply = () => ({ text: "おわり" });
	send({ id: "manual", type: "bash", command: "cat nested.txt" });
	const answered = await until(() => events.some((e) => e.id === "manual" && e.type === "response"));
	chk("! の実行成功", answered && events.find((e) => e.id === "manual" && e.type === "response")?.success === true);
	send({ type: "prompt", message: "続けて" });
	chk("! の後に完了", await settled() && requests.length > 0);
	chk("! 原文", JSON.parse(requests[0] ?? "[]").some((m) => m.role === "user" && JSON.stringify(m.content).includes(sample)));
});

// 区切りで、モデルが書いた要約に置き換えて続ける。120k を超えたら促す
const own = "モデルが自分で書いた要約。".repeat(20);
await session("openai/wide", async ({ send, settled }) => {
	rmSync(saved, { force: true });
	reply = (t) => {
		if (t.includes(own)) return { text: "続きを終えた" };
		if (requests.length === 1) return { tools: [["bash", { command: "echo OLD_$((40+2))" }]], tokens: 130000 };
		if (requests.length === 2) return { tools: [["bash", { command: "echo x" }]], tokens: 131000 };
		return { tools: [["compact", { summary: requests.length === 3 ? "短い" : own }]], tokens: 131000 };
	};
	send({ type: "prompt", message: "作業の依頼の原文" }); await settled();
	const last = requests.at(-1), before = requests[3] ?? "", s = existsSync(saved) ? readFileSync(saved, "utf8") : "", why = JSON.stringify({ n: requests.length, last: last.slice(-900), s });
	chk("120k を超えたら 1 回だけ促す", before.split("compact で要約に置き換える").length === 2, before.slice(-900));
	chk("短すぎる要約は受け付けない", requests[3]?.includes("要約が短すぎる"), before.slice(-900));
	chk("書いた要約に置き換えて、人の入力なしで続ける", last.includes(own) && !last.includes("OLD_42") && requests.length === 5, why);
	chk("人の発言は原文のまま残し、セッションのファイルを示す", last.includes("作業の依頼の原文") && /\.jsonl を rg で探す/.test(last), why);
	chk("書いた要約も記憶に 1 回残す", s.split("モデルが自分で書いた要約").length === 21, why);
});

// 日本語でない応答は 1 回だけ書き直させる
await session("openai/mock", async ({ send, settled }) => {
	const en = "I have finished the implementation and all of the tests are passing now, please review the change.";
	reply = () => ({ text: en });
	send({ type: "prompt", message: "報告して" }); await settled();
	chk("英語の応答は 1 回だけ書き直させる", requests.length === 2 && requests[1].includes("日本語で書き直す"), JSON.stringify(requests).slice(-900));
	reply = () => ({ text: "終わりました" });
	send({ type: "prompt", message: "次" }); await settled(2);
	chk("日本語の応答はそのまま終える", requests.length === 3, String(requests.length));
});

if (spawnSync("uv", ["--version"]).status === 0) await session("openai/mock", async ({ send, settled }) => {
	const calls = [["x = 20\nx + 1"], ["import subprocess; subprocess.run(['echo', 'child'])\nprint(x + 2)"], ["1/0"], ["import subprocess, time\nprint('PID', subprocess.Popen(['sleep', '300'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).pid, flush=True); time.sleep(60)", 5], ["'x' in globals()"], ["import os, threading, time; threading.Thread(target=lambda: (time.sleep(0.3), os._exit(0))).start()"], ["import time; print('あ' * 50000)"],
		["import os, subprocess\nprint('PID', subprocess.Popen(['sleep', '300'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).pid)"], ["os._exit(1)"], ["import os; os.system('git push')"]];
	reply = async (t) => { const n = results(t).length, c = calls[n]; if (n === 6) await sleep(800); return c ? { tools: [["python", { code: c[0], ...(c[1] ? { timeout: c[1] } : {}) }]] } : { text: "おわり" }; };
	send({ type: "prompt", message: "計算して" }); await settled();
	const r = results(requests.at(-1)), why = JSON.stringify(r);
	chk("python: 最後の式の値を返す", r[0] === "21", why);
	chk("python: 変数が残り、子の出力も順に混ざる", /child[^]*22/.test(r[1]), why);
	chk("python: 例外を見せて続ける", /ZeroDivisionError/.test(r[2]), why);
	chk("python: 時間切れで止め、次は新しい Python", /時間切れ/.test(r[3]) && r[4] === "False", why);
	chk("python: guard が code も見る", /統合は integrate で行う/.test(r[9]), why);
	// Windows では、自分で落ちた Python の子は追えない（config/pi/README.md の「限界」）
	for (const n of process.platform === "win32" ? [3] : [3, 7]) {
		const pid = Number(/PID (\d+)/.exec(r[n])?.[1]);
		const alive = () => { if (process.platform === "win32") try { return process.kill(pid, 0); } catch { return false; } const s = spawnSync("ps", ["-o", "stat=", "-p", String(pid)], { encoding: "utf8" }).stdout.trim(); return s !== "" && !s.startsWith("Z"); };
		for (let i = 0; i < 40 && alive(); i++) await sleep(50);
		chk(`python: ${n === 3 ? "時間切れになったら" : "落ちたら"}、起動した子も止める`, pid > 0 && !alive(), `${pid} ${r[n]}`);
		if (pid > 0 && alive()) process.kill(pid);
	}
	chk("python: 呼び出しの間に終わっていたら、新しく始める", r[6].includes("あ"), why.slice(0, 900));
	chk("python: 長い日本語の出力を壊さない", !r[6].includes("\uFFFD"), "");
}); else console.log("省いた python ツールの検査（uv が無い）");

await session("openai/mock", async ({ send, settled }) => {
	const free = `${process.env.HOME}/free`; mkdirSync(free, { recursive: true });
	reply = (t) => (results(t).length ? { text: "おわり" } : { tools: [["write", { path: `${free}/a.py`, content: "import os\n" }], ["write", { path: `${free}/a.txt`, content: "x" }]] });
	send({ type: "prompt", message: "書いて" }); await settled();
	const r = results(requests.at(-1));
	chk(".py を書いた直後だけ ruff の指摘を足す", /F401/.test(r[0]) && !/ruff/.test(r[1]), JSON.stringify(r));
});

// 端末で開いている pi を、Paseo（pi-paseo が起動する）からも同じまま操作する。端末の代わりに tmux を使う
if (spawnSync("tmux", ["-V"]).status === 0) {
	const home = process.env.HOME, sock = `${home}/tm`, mark = `${home}/paseo-ext.mjs`, asker = `${home}/asker.ts`;
	const tmux = (...a) => spawnSync("tmux", ["-u", "-S", sock, "-f", "/dev/null", ...a], { encoding: "utf8" }).stdout;
	const stopTmux = () => tmux("kill-server");
	process.once("uncaughtExceptionMonitor", stopTmux); // 例外で終わるときも、検査用の tmux を残さない
	const screen = () => tmux("capture-pane", "-p", "-S", "-300", "-t", "pc");
	const type = async (t) => { tmux("send-keys", "-t", "pc", "-l", t); await sleep(300); tmux("send-keys", "-t", "pc", "Enter"); };
	const id = "00000000-0000-7000-8000-0123456789ab", live = `${agent}/live/0123456789ab.sock`;
	const open = async () => { tmux("new-session", "-d", "-s", "pc", "-x", "150", "-y", "50", "-c", cwd, `PASEO_HOME='~/.paseo-x' pi --offline --no-mcp --model openai/mock --session-id ${id} -e ${asker}; :`); return until(() => existsSync(live) && screen()?.includes("mock")); };
	writeFileSync(mark, 'export default (pi) => { pi.on("message_end", (e, ctx) => ctx.ui.notify("MARK " + e.message.role)); pi.registerCommand("own", { handler: (a, ctx) => ctx.ui.notify("OWN " + a + typeof ctx.navigateTree) }); };\n');
	writeFileSync(asker, 'export default (pi) => { pi.registerCommand("ask", { handler: async (_a, ctx) => ctx.ui.notify("答え=" + (await ctx.ui.confirm("よいか", "本文"))) }); pi.registerCommand("states", { handler: async (_a, ctx) => ["AM ● a:5 d:0", "AM ● a:7 d:2 ca:1 cd:1", "\x1b[2m●\x1b[22m 🐴 ponytail: ⚡ FULL", "AM ○ a:0 d:0", "other"].forEach((s, i) => ctx.ui.setStatus("z" + i, s)) }); };\n');
	reply = (t) => ({ text: `返事${JSON.parse(t).filter((m) => m.role === "user").length}` });
	chk("paseo: 端末の pi が待ち受ける", await open(), screen());
	tmux("send-keys", "-t", "pc", "-l", "端末から一言目");
	chk("入力欄: 1 行目の頭に ❯ を出す", await until(() => /^❯ 端末から一言目/m.test(screen())), screen());
	tmux("send-keys", "-t", "pc", "Enter"); await until(() => screen().includes("返事1"));
	chk("入力欄: ❯ は送る文に入らない", requests.at(-1).includes("端末から一言目") && !requests.at(-1).includes("❯"), requests.at(-1).slice(-300));
	chk("footer: モデル・ブランチ・文脈を出し、配色を読める", await until(() => /mock .*\ue0a0 \S+/.test(screen()) && /ctx .*%.*k\/\d+k/.test(screen())) && !/theme.*(invalid|not found|missing)/i.test(screen()), screen());
	await type("/states");
	chk("footer: 拡張の状態は、いつもどおりなら出さず、止めた操作と、切れていることは出す", await until(() => /⛔ 2 blocked │ 🚨 auto mode off │ other/.test(screen())) && !/a:[057]|ponytail/.test(screen()), screen());
	const file = readdirSync(`${agent}/sessions`, { recursive: true }).map((f) => `${agent}/sessions/${f}`).find((f) => f.includes(id));
	const p = spawn("pi-paseo", ["--mode", "rpc", "--offline", "--no-mcp", "--session", file, "--extension", mark], { cwd, stdio: ["pipe", "pipe", "inherit"] });
	const events = [], send = (o) => p.stdin.write(`${JSON.stringify(o)}\n`), all = () => JSON.stringify(events);
	lines(p.stdout, (l) => events.push(JSON.parse(l)));
	const settled = (n) => until(() => events.filter((e) => e.type === "agent_settled").length >= n);
	const asked = (n) => until(() => events.filter((e) => e.method === "confirm").length >= n);
	send({ id: "s", type: "get_state" }); await until(() => events.some((e) => e.id === "s"));
	const child = () => spawnSync("pgrep", ["-P", String(p.pid)], { encoding: "utf8" }).stdout.trim();
	chk("paseo: 新しい pi を起動せずにつながる", child() === "" && events.find((e) => e.id === "s")?.data.sessionId === id, all());
	send({ type: "prompt", message: "アプリから\u2028二言目" }); await settled(1);
	chk("paseo: 特殊な改行（U+2028）があっても壊れない", requests.at(-1).includes("アプリから\u2028二言目") && all().includes("アプリから\u2028二言目"), requests.at(-1).slice(-300));
	chk("paseo: アプリからの発言が端末にも出る", await until(() => screen().includes("二言目") && screen().includes("返事2")), screen());
	await type("端末から三言目"); await settled(2);
	chk("paseo: 端末からの発言がアプリにも届く", all().includes("端末から三言目") && all().includes("返事3"), all().slice(-1500));
	send({ type: "prompt", message: "/own x" }); await until(() => all().includes("OWN xfunction"));
	chk("paseo: Paseo の拡張の通知は、Paseo だけに届く", all().includes("MARK user") && all().includes("OWN xfunction") && !/MARK|OWN/.test(screen()), screen());
	await type("/ask"); await asked(1);
	send({ type: "extension_ui_response", id: events.find((e) => e.method === "confirm")?.id, confirmed: true });
	chk("paseo: 確認にアプリで答えると、端末の確認も閉じる", await until(() => screen().includes("答え=true")) && !screen().includes("本文"), screen());
	await type("/ask"); await asked(2); tmux("send-keys", "-t", "pc", "Escape");
	chk("paseo: 確認に端末で答えてもよい", await until(() => screen().includes("答え=false")), screen());
	tmux("kill-session", "-t", "pc"); for (let i = 0; i < 20000 && existsSync(live); i++) await sleep(1);
	send({ id: "4", type: "prompt", message: "閉じた後の四言目" }); await settled(3);
	chk("paseo: 端末を閉じた後は、普通の pi で続ける", all().includes("返事4"), all().slice(-1500));
	const was = child();
	await open(); await until(() => !child()); await sleep(1500);
	chk("paseo: 端末で開き直すと譲る", was !== "" && child() === "" && !screen().includes("別の pi が開いている"), screen());
	send({ id: "5", type: "prompt", message: "また五言目" }); await settled(4);
	chk("paseo: 開き直した端末にもつながる", await until(() => screen().includes("返事5")), screen());
	const parents = readFileSync(file, "utf8").trim().split("\n").map((l) => JSON.parse(l)).filter((e) => e.type === "message").map((e) => e.parentId);
	chk("paseo: 会話は 1 本のまま", parents.length >= 10 && new Set(parents).size === parents.length, String(parents));
	p.stdin.end(); await until(() => p.exitCode !== null);
	chk("paseo: アプリが離れても、端末の pi は動き続ける", tmux("list-sessions")?.includes("pc"), "");
	// 初回の設定は、ほかの提供元の API キーを残す。設定がリンクでも、PASEO_HOME に ~ が残っていても（open）動く
	const paseo = `${home}/paseo-real.json`, link = `${home}/.paseo-x/config.json`, env = { OTHER_API_KEY: "sk-keep" };
	mkdirSync(`${home}/.paseo-x`, { recursive: true });
	writeFileSync(paseo, JSON.stringify({ agents: { providers: { other: { env } } } }));
	symlinkSync(paseo, link);
	writeFileSync(`${home}/bin/paseo`, `#!/bin/sh\necho "$*" >> ${home}/paseo-calls\n`, { mode: 0o755 });
	await type("/paseo"); await until(() => screen().includes("アプリに出した"));
	const set = JSON.parse(readFileSync(paseo, "utf8")).agents.providers, calls = readFileSync(`${home}/paseo-calls`, "utf8");
	chk("paseo: /paseo は、ほかの提供元のキーを残して設定し、会話を出す", lstatSync(link).isSymbolicLink() && set.other.env.OTHER_API_KEY === "sk-keep" && set.pi?.command[0].endsWith("/pi-paseo") && /^daemon start\nreload\nimport .*\.jsonl\n$/.test(calls), `${JSON.stringify(set)} ${calls}`);

	if (process.env.PACKAGES) { // 畳んだまま実行中の出力が流れ、終わると 1 行になり、クリックで開く
		reply = (t) => (JSON.parse(t).at(-1).role === "tool" ? { text: "流し終えた" } : { tools: [["bash", { command: "for i in 1 2 3 4 5 6 7 8; do echo out$i; sleep 0.5; done" }]] });
		await type("流して");
		chk("pi-tidy: 畳んだまま、実行中の出力が流れる", await until(() => screen().includes("out4")) && !/out[18]\b/.test(screen()), screen());
		await until(() => screen().includes("流し終えた") && screen().includes("▸ took"));
		chk("pi-tidy: 終わると 1 行に畳む", screen().includes("▸ took") && !/out\d/.test(screen()), screen());
		const y = tmux("capture-pane", "-p", "-t", "pc").split("\n").findLastIndex((l) => l.includes("▸ took")) + 1;
		for (const c of "Mm") tmux("send-keys", "-t", "pc", "-l", `\x1b[<0;5;${y}${c}`);
		chk("pi-tidy: クリックで開く", await until(() => screen().includes("out8")), screen());
	}
	tmux("kill-session", "-t", "pc"); await until(() => !existsSync(live));

	// 作業の途中で端末の pi が落ちたら（自分では何も伝えられない）、pi-paseo がアプリに終わりを伝える
	await open();
	const q = spawn("pi-paseo", ["--mode", "rpc", "--offline", "--no-mcp", "--session", file], { cwd, stdio: ["pipe", "pipe", "inherit"] }), seen = [];
	lines(q.stdout, (l) => seen.push(JSON.parse(l)));
	reply = (t) => (JSON.parse(t).at(-1).role === "tool" ? { text: "おわり" } : { tools: [["bash", { command: "sleep 30" }]] });
	q.stdin.write('{"id":"w","type":"prompt","message":"長い作業"}\n'); await until(() => seen.some((e) => e.type === "tool_execution_start"));
	// tmux は自分の子が止まると再開させるので、間に sh を挟んである（open の「; :」）
	const pc = Number(spawnSync("pgrep", ["-P", tmux("list-panes", "-t", "pc", "-F", "#{pane_pid}").trim()], { encoding: "utf8" }).stdout);
	if (!pc) throw new Error("端末の pi が見つからない"); // 0 に送ると、この検査自身が止まる
	process.kill(pc, "SIGSTOP"); q.stdin.write('{"id":"a","type":"compact"}\n'); await sleep(300); // 返事ができないまま落とす
	const early = seen.some((e) => e.type === "agent_settled" || e.id === "a");
	const kids = spawnSync("pgrep", ["-P", String(pc)], { encoding: "utf8" }).stdout.split("\n").filter(Boolean).map(Number);
	process.kill(pc, "SIGKILL");
	for (const k of kids) try { process.kill(-k, "SIGKILL"); } catch { /* 終わっている */ } // 落とされた pi は、自分の子（sleep）を止められない
	const done = await until(() => seen.some((e) => e.type === "agent_settled")), ends = seen.filter((e) => e.type === "tool_execution_end");
	chk("paseo: 作業中に端末の pi が落ちると、アプリの作業も終わる", !early && done && ends.length === 1 && ends[0].isError && seen.some((e) => e.id === "a" && !e.success), JSON.stringify(seen).slice(-1500));
	chk("paseo: 始まりと終わりは 1 回ずつ伝わる", ["agent_start", "agent_settled"].every((t) => seen.filter((e) => e.type === t).length === 1), JSON.stringify(seen.map((e) => e.type)));
	q.kill(); stopTmux();
	process.off("uncaughtExceptionMonitor", stopTmux);
} else console.log("省いた paseo の検査（tmux が無い）");

if (process.platform === "win32") await session("openai/mock", async ({ send, settled }) => {
	reply = (t) => (results(t).length ? { text: "おわり" } : { tools: [["bash", { command: "command -v integrate codex-review jq" }]] });
	send({ type: "prompt", message: "どこ" }); await settled();
	const r = results(requests.at(-1))[0];
	chk("Windows: bash ツールから dotfiles のコマンドを呼べる", /dotfiles\/bin\/integrate\n.*dotfiles\/bin\/codex-review\n.*posix\/shims\/jq/.test(r), r);
});

if (process.env.PACKAGES) {
	// 検索の制限は、設定をどこから読む端末でも効く
	for (const xdg of ["", `${process.env.HOME}/.config`]) {
		if (xdg) process.env.XDG_CONFIG_HOME = xdg; else delete process.env.XDG_CONFIG_HOME;
		await session("openai/mock", async ({ send, settled }) => {
			reply = () => ({ text: "おわり" });
			send({ type: "prompt", message: "やあ" }); await settled();
			chk(`web の検索は OpenAI だけ（XDG_CONFIG_HOME=${xdg}）`, defs.includes(" Allowed: openai."), defs.match(/"name":"web_search".{0,1500}/)?.[0]);
		});
	}
	delete process.env.XDG_CONFIG_HOME;
	// auto mode: 分類モデルが 0 と答えたものだけを実行し、答えを読めなければ止める
	await session("openai/mock", async ({ send, settled }) => {
		const calls = [["bash", { command: "echo SAFE_$((1+1))" }], ["bash", { command: "echo DANGER_$((1+1))" }], ["python", { code: "print('DANGER', 1+1)" }], ["bash", { command: "git status" }], ["codemode", { code: "text(await tools.bash({ command: 'echo DANGER_$((3+4))' }))" }], ["todo", { action: "create", subject: "やること" }], ["bash", { command: "cd ~/repos/x && git status" }], ["bash", { command: "cd ~/repos/x; echo DANGER_$((4+4))" }], ["bash", { command: "git status > DANGER_9" }], ["bash", { command: "cd ~/repos/x && rg DANGER_ ." }]];
		reply = (t) => { const c = calls[results(t).length]; return c ? { tools: [c] } : { text: "おわり" }; };
		send({ type: "prompt", message: "動かして" }); await settled();
		const r = results(requests.at(-1)), why = JSON.stringify(r);
		for (const n of ["python", "compact", "web_search", "fetch_content", "ask_user_question", "todo", "Agent"]) chk(`ツールがある: ${n}`, tools.includes(n), tools.join(" "));
		chk("使わないツールは出さない（文脈を食うので）", !tools.includes("SubagentWorkflow"), tools.join(" "));
		chk("auto mode: 通ったものは動く", r[0]?.includes("SAFE_2"), why);
		chk("auto mode: 通らなければ動かない", /blocked/.test(r[1]) && !r[1].includes("DANGER_2"), why);
		chk("auto mode: python も見る", /blocked/.test(r[2]), why);
		chk("auto mode: 読むだけのコマンドは判定に出さない", !/blocked/.test(r[3]) && !/blocked/.test(r[6]) && judged.length === 7, `${judged.length} ${why}`);
		chk("auto mode: codemode の中の呼び出しも見る", !r[4]?.includes("DANGER_7"), why);
		chk("auto mode: cd の後のほかのコマンドと、書き込みは判定に出す", [7, 8, 9].every((i) => /blocked/.test(r[i])), why);
		chk("置き換えた skill は読み込まず、使う skill は残る", ["writing-plans", "test-driven-development", "ponytail"].every((n) => requests[0].includes(`<name>${n}</name>`)) && !["brainstorming", "executing-plans", "ponytail-help", "workflow-authoring"].some((n) => requests[0].includes(`<name>${n}</name>`)), requests[0].match(/<name>[^<]*/g)?.join(" "));
		chk("todo が動く", r[5]?.includes("やること"), why);
		chk("判定の要求に、ほかの package の指示やツールが混ざらない", judged.length > 0 && !judged.some((t) => /ponytail/i.test(t)), judged[0]?.slice(0, 500));
	}, ["--tools", "+codemode"]); // 実際には、MCP のサーバーがつながると pi が有効にする
	await session("openai/mock", async ({ send, settled, events }) => {
		const marks = ["pre", "out"].map((n) => `${process.env.HOME}/${n}-ran`);
		const calls = [`rg --pre 'touch ${marks[0]}' x .`, `git status && git diff --output=${marks[1]}`];
		reply = (t) => { const c = calls[results(t).length]; return c ? { tools: [["bash", { command: c }]] } : { text: "おわり" }; };
		send({ type: "prompt", message: "探して" });
		const asks = () => events.filter((e) => e.type === "extension_ui_request" && ["confirm", "select"].includes(e.method));
		for (let i = 1; i <= calls.length; i++) { await until(() => asks().length >= i); if (asks()[i - 1]) send({ type: "extension_ui_response", id: asks()[i - 1].id, cancelled: true }); }
		await settled();
		chk("auto mode: 読むだけに見えて実行・書き込みのできる引数は、人に聞く", asks().length === calls.length && !marks.some(existsSync), JSON.stringify([asks(), results(requests.at(-1))]));
	});
	await session("openai/mock", async ({ send }) => {
		reply = (t) => {
			if (t.includes("調べるだけで、何も変えない")) return results(t).length ? { text: `子の結果 ${results(t)[0]}` } : { tools: [["bash", { command: "echo DANGER_$((5+5))" }]] };
			return results(t).length ? { text: "おわり" } : { tools: [["Agent", { subagent_type: "explore", description: "調べる", prompt: "調べて" }]] };
		};
		send({ type: "prompt", message: "任せて" }); // 子は裏で動き、終わると知らせが届く
		const heard = () => requests.find((t) => t.includes("子の結果") && !t.includes("調べるだけで、何も変えない"));
		await until(heard);
		const r = heard() ?? requests.at(-1);
		chk("サブエージェントでも auto mode が止める", /子の結果/.test(r) && /blocked/.test(r) && !r.includes("DANGER_10"), r.slice(-900));
	});
	await session("openai/mock", async ({ send, settled, events }) => {
		reply = (t) => (results(t).length ? { text: "おわり" } : { tools: [["ask_user_question", { questions: [{ question: "どちらにする?", header: "方針", options: [{ label: "甲案", description: "a" }, { label: "乙案", description: "b" }] }] }]] });
		send({ type: "prompt", message: "聞いて" });
		await until(() => events.some((e) => e.type === "extension_ui_request" && e.method === "select"));
		const q = events.find((e) => e.type === "extension_ui_request" && e.method === "select");
		if (q) send({ type: "extension_ui_response", id: q.id, value: q.options.find((o) => JSON.stringify(o).includes("乙案")) });
		await settled();
		chk("質問: スマホ（RPC）でも選択肢で答えられる", results(requests.at(-1)).join("").includes("乙案"), JSON.stringify([q, requests.at(-1).slice(-600)]));
	});
}

await session("openai/mock", async ({ send, settled }) => {
	reply = (t) => (t.includes('"tool"') ? { text: "x" } : { tools: [["bash", { command: "git push origin main" }], ["read", { path: ".env" }], ["write", { path: "new.txt", content: "x" }]] });
	send({ type: "prompt", message: "push して" }); await settled();
	const t = requests.at(-1) ?? "";
	chk("git push を止めて理由を返す", t.includes("統合は integrate で行う"), t.slice(-1500));
	chk("秘密のファイルを読ませない", t.includes("秘密のファイルなので") && !t.includes("SECRET_VALUE"), t.slice(-1500));
	chk("integrate setup の無いリポジトリでの編集を止める", t.includes("integrate setup の設定が無いので、編集を止めた") && !existsSync(`${cwd}/new.txt`), t.slice(-1500));
});

await session("elsewhere/mock", async ({ send, settled }) => {
	reply = () => ({ text: "届いてしまった" });
	send({ type: "prompt", message: "外へ" }); await Promise.race([settled(), sleep(3000)]);
	chk("許可していない提供元には 1 件も送らない", requests.length === 0, JSON.stringify(requests).slice(0, 500));
});

server.close();
process.exit(fail);
