// bin/pi-discord を、偽の Discord（REST と Gateway）につなぐ。引数: リポジトリ、これから作る HOME。前半は偽の pi、後半は本物の pi（あれば）と偽の oMLX
import { spawn, spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { chmodSync, existsSync, mkdirSync, readFileSync, symlinkSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";

const [, , ROOT, HOME] = process.argv;
let fail = 0;
const chk = (name, ok, more = "") => {
	if (!ok) { fail = 1; console.log(`FAIL ${name} ${typeof more === "string" ? more : JSON.stringify(more)}`); } else if (process.env.V) console.log(`ok   ${name}`);
};
const until = async (cond, ms = 30_000) => { for (const end = Date.now() + ms; Date.now() < end; await new Promise((ok) => setTimeout(ok, 20))) if (cond()) return true; return false; };

// ---- 偽の Discord
const posts = [], callbacks = [], hello = []; // 投稿、ボタンへの返事、つないだときの最初の要求
let sock, limited = false, deny = false;
const frame = (o, op = 1) => { const b = Buffer.isBuffer(o) ? o : Buffer.from(JSON.stringify(o)); const h = b.length < 126 ? Buffer.from([0x80 | op, b.length]) : Buffer.from([0x80 | op, 126, b.length >> 8, b.length & 255]); return Buffer.concat([h, b]); };
const server = createServer((req, res) => {
	let body = "";
	req.setEncoding("utf8").on("data", (d) => (body += d)).on("end", () => {
		const json = (code, o, h = {}) => { res.writeHead(code, { "content-type": "application/json", ...h }); res.end(o && JSON.stringify(o)); };
		if (req.url === "/v1/chat/completions") return model(JSON.parse(body), res);
		if (req.headers.authorization !== "Bot Tk-9x" || deny) return json(401, {});
		if (req.url === "/gateway/bot") return json(200, { url: `ws://127.0.0.1:${server.address().port}` });
		if (req.url.endsWith("/typing")) return json(204);
		if (req.url.endsWith("/callback")) { callbacks.push(JSON.parse(body)); return json(204); }
		if (!limited) { limited = true; return json(429, {}, { "retry-after": "0.05" }); } // 最初の投稿は断る
		posts.push({ url: req.url, ...JSON.parse(body) });
		json(200, {});
	});
});
server.on("upgrade", (req, s) => {
	s.on("error", () => {});
	s.write(`HTTP/1.1 101 x\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ${createHash("sha1").update(`${req.headers["sec-websocket-key"]}258EAFA5-E914-47DA-95CA-C5AB0DC85B11`).digest("base64")}\r\n\r\n`);
	s.write(frame({ op: 10, d: { heartbeat_interval: 100 } }));
	let buf = Buffer.alloc(0);
	s.on("data", (d) => {
		buf = Buffer.concat([buf, d]);
		while (buf.length >= 2) {
			let n = buf[1] & 127, at = 2;
			if (n === 126) { if (buf.length < 4) return; n = buf.readUInt16BE(2); at = 4; }
			if (buf.length < at + 4 + n) return;
			const op = buf[0] & 15, mask = buf.subarray(at, at + 4), data = Buffer.from(buf.subarray(at + 4, at + 4 + n).map((x, i) => x ^ mask[i % 4]));
			buf = buf.subarray(at + 4 + n);
			if (op === 8) return void s.end();
			const o = JSON.parse(data);
			if (o.op === 1) s.write(frame({ op: 11 }));
			if (o.op !== 2 && o.op !== 6) continue;
			hello.push(o); sock = s;
			if (o.op === 2) s.write(frame({ op: 0, s: 1, t: "READY", d: { session_id: "S", resume_gateway_url: `ws://127.0.0.1:${server.address().port}` } }));
		}
	});
});
await new Promise((ok) => server.listen(0, "127.0.0.1", ok));
const base = `http://127.0.0.1:${server.address().port}`;
let seq = 1;
const emit = (t, d) => sock.write(frame({ op: 0, s: ++seq, t, d }));
const say = (content, user = "1", channel = "10", more = {}) => emit("MESSAGE_CREATE", { channel_id: channel, content, author: { id: user }, ...more });
const click = (custom_id, user = "1") => emit("INTERACTION_CREATE", { type: 3, id: "5", token: "t", channel_id: "10", member: { user: { id: user } }, data: { custom_id }, message: { content: "Q" } });
const said = (s) => posts.some((p) => p.content.includes(s));

// ---- 偽の pi: 受けた行を残し、発言に応じて答える
mkdirSync(`${HOME}/.config/pi-discord`, { recursive: true });
for (const d of ["bin", "work"]) mkdirSync(`${HOME}/${d}`);
writeFileSync(`${HOME}/bin/pi`, `#!${process.execPath}
const { appendFileSync } = require("node:fs");
const note = (l) => appendFileSync(process.env.HOME + "/got", l + "\\n"), out = (o) => console.log(JSON.stringify(o));
note(JSON.stringify({ pid: process.pid, start: process.argv.slice(2), cwd: process.cwd(), env: JSON.stringify(process.env).includes("Tk-9x") }));
const text = (t) => out({ type: "message_end", message: { role: "assistant", content: [{ type: "thinking", thinking: "ひみつの考え" }, { type: "text", text: t }] } });
const ask = (o) => out({ type: "extension_ui_request", ...o });
let rest = "";
process.stdin.on("data", (d) => { const all = (rest + d).split("\\n"); rest = all.pop(); for (const l of all) {
  note(l); const o = JSON.parse(l), m = o.message;
  if (o.type === "extension_ui_response") { text("答え=" + JSON.stringify(o.confirmed ?? o.value ?? "cancel")); out({ type: "agent_settled" }); }
  if (o.type !== "prompt") continue;
  if (m === "落ちて") process.exit(3);
  out({ type: "agent_start" });
  if (m === "確認") ask({ id: "u1", method: "confirm", title: "消す?" });
  else if (m === "選択") ask({ id: "u2", method: "select", title: "どれ", options: ["a", "b", "c", "d", "e", "f"] });
  else if (m === "入力") ask({ id: "u3", method: "input", title: "名前は" });
  else { text(m === "長文" ? "\`\`\`js\\n" + "x = 1;\\n".repeat(600) + "\`\`\`" : "受けた: " + m); out({ type: "agent_settled" }); }
} });
`);
chmodSync(`${HOME}/bin/pi`, 0o755);
const CONF = `${HOME}/.config/pi-discord/config.json`;
const configure = (o = {}, mode = 0o600) => { writeFileSync(CONF, JSON.stringify({ token: "Tk-9x", users: ["1"], channels: { 10: "~/work" }, ...o })); chmodSync(CONF, mode); };
const env = { ...process.env, HOME, PATH: `${HOME}/bin:${process.env.PATH}`, PI_DISCORD_API: base, GIT_CONFIG_GLOBAL: "/dev/null", TMUX_PANE: "", PI_OFFLINE: "1" };
const got = () => (existsSync(`${HOME}/got`) ? readFileSync(`${HOME}/got`, "utf8") : "");
let log = "";
const run = () => { const p = spawn(process.execPath, [`${ROOT}/bin/pi-discord`], { env, stdio: ["ignore", "ignore", "pipe"] }); p.stderr.on("data", (d) => (log += d)); return p; };
const ended = (p) => until(() => p.exitCode !== null || p.signalCode !== null, 10_000);

configure({}, 0o644);
let p = run(); await ended(p);
chk("ほかの人が読める設定では、失敗にせず止まる", p.exitCode === 0 && log.includes("chmod 600"), log);
configure({ users: [] }); log = ""; p = run(); await ended(p);
chk("users が空なら動かない（誰でも使える状態にしない）", p.exitCode === 0 && log.includes("users"), log);
configure(); deny = true; log = ""; p = run(); await ended(p); deny = false;
chk("token が間違っていれば、繰り返さず止まる", p.exitCode === 0 && log.includes("token を受け付けない") && !log.includes("Tk-9x"), log);

p = run();
try {
	await until(() => sock);
	say("他人", "2"); say("別の場所", "1", "11"); say("Bot", "1", "10", { author: { id: "1", bot: true } });
	say("こんにちは");
	chk("発言を pi に渡し、答えを投稿する（429 なら待ってやり直す）", await until(() => said("受けた: こんにちは")), posts);
	chk("許していない人・場所・Bot の発言は渡さない", !/他人|別の場所|"Bot"/.test(got()), got());
	chk("考えは投稿せず、通知も飛ばさない", !said("ひみつ") && posts.every((x) => x.allowed_mentions.parse.length === 0), posts);
	const start = JSON.parse(got().split("\n")[0]);
	chk("決めたディレクトリで、続きから起動し、token を渡さない", start.cwd.endsWith("/work") && start.start.includes("--continue") && !start.env, start);

	say("長文"); await until(() => posts.length >= 4);
	const parts = posts.slice(1);
	chk("長い答えは分け、コードの囲みを保つ", parts.length >= 2 && parts.every((x) => x.content.length <= 2000 && x.content.split("```").length % 2 === 1), parts.map((x) => x.content.length));

	const button = async (word, i) => { await until(() => posts.at(-1).content.includes(word) && posts.at(-1).components); return posts.at(-1).components?.flatMap((r) => r.components)[i]?.custom_id; };
	say("確認"); const yes = await button("消す?", 0);
	click(yes, "2"); await until(() => callbacks.length === 1);
	chk("許していない人のボタンは効かない", callbacks[0]?.type === 4 && !got().includes("extension_ui_response"), callbacks);
	click(yes); chk("確認にボタンで答える", await until(() => said("答え=true")), posts.at(-1));
	click(yes); await until(() => callbacks.length === 3);
	chk("同じボタンは 2 度効かない", callbacks.at(-1)?.type === 4 && got().split("extension_ui_response").length === 2, callbacks);
	say("選択"); click(await button("どれ", 5)); chk("6 つ目の選択肢も選べる", await until(() => said('答え="f"')), posts.at(-1));
	say("入力"); await until(() => said("名前は")); say("花子"); chk("入力には次の発言で答える", await until(() => said('答え="花子"')), posts.at(-1));
	say("確認"); await button("消す?", 0); say("!stop");
	chk("!stop は、待っている確認も順番待ちも取り消して止める", await until(() => /"cancelled":true[^]*"clear_queue"[^]*"abort"/.test(got())), got());
	say("!new"); chk("!new で新しい会話にする", await until(() => got().includes("new_session")), got());

	mkdirSync(`${HOME}/.pi/agent`, { recursive: true });
	writeFileSync(`${HOME}/.pi/agent/settings.json`, JSON.stringify({ enabledModels: ["a/b", "omlx/x/y"] }));
	say("!model"); click(await button("使うモデル", 1));
	chk("!model で、選んだモデルに替える", await until(() => got().includes('{"type":"set_model","provider":"omlx","modelId":"x/y"}')), got().slice(-300));

	say("落ちて"); chk("pi が落ちたら知らせる", await until(() => said("終了コード 3")), posts.at(-1));
	say("もう一度"); chk("次の発言で起動し直す", await until(() => said("受けた: もう一度")), posts.at(-1));

	sock.destroy(); // 切れたら、続きから受け取る
	chk("切れたら、続きから受け取り直す", await until(() => hello.at(-1).op === 6 && hello.at(-1).d.session_id === "S" && hello.at(-1).d.seq === seq), hello);
	say("戻った"); chk("つなぎ直した後も使える", await until(() => said("受けた: 戻った")), posts.at(-1));
} finally { p.kill(); await ended(p); }
const pid = Number(got().match(/"pid":(\d+)/g).at(-1).slice(6));
chk("止めたら、pi も終わらせてから終わる", (() => { try { return !process.kill(pid, 0); } catch { return true; } })(), String(pid));

const notify = async (...a) => { const c = spawn(process.execPath, [`${ROOT}/bin/pi-discord`, ...a], { env, stdio: "ignore" }); await ended(c); return c.exitCode; };
chk("send は投稿だけして終わる", (await notify("send", "控えに", "失敗")) === 0 && posts.at(-1).content === "控えに 失敗" && posts.at(-1).url === "/channels/10/messages", posts.at(-1));
deny = true; chk("send は、投稿できなければ失敗で終わる", (await notify("send", "x")) === 1); deny = false;
chk("send は、文が無ければ失敗で終わる", (await notify("send")) === 2);

// ---- 本物の pi: サーバーの設定（つなぎ先だけ替える）で、答えが Discord に出る
const asked = [];
function model(json, res) {
	asked.push(json);
	res.writeHead(200, { "content-type": "text/event-stream" });
	const send = (delta, finish_reason = null, usage) => res.write(`data: ${JSON.stringify({ id: "x", object: "chat.completion.chunk", created: 1, model: json.model, choices: [{ index: 0, delta, finish_reason }], usage })}\n\n`);
	send({ role: "assistant", content: "本物の pi の答え" }); send({}, "stop", { prompt_tokens: 9, completion_tokens: 1, total_tokens: 10 });
	res.end("data: [DONE]\n\n");
}
if (spawnSync("pi", ["--version"]).status === 0) {
	const A = `${HOME}/.pi/agent`, S = `${ROOT}/config/pi/server`;
	mkdirSync(`${A}/extensions`, { recursive: true });
	for (const f of ["guard", "japanese", "context"]) symlinkSync(`${ROOT}/config/pi/extensions/${f}.ts`, `${A}/extensions/${f}.ts`);
	for (const f of ["integrate-hook", "integrate", "japanese-check"]) symlinkSync(`${ROOT}/bin/${f}`, `${HOME}/bin/${f}`);
	writeFileSync(`${A}/settings.json`, JSON.stringify({ ...JSON.parse(readFileSync(`${S}/settings.json`, "utf8")), packages: [], theme: undefined }));
	writeFileSync(`${A}/auth.json`, JSON.stringify({ "openai-codex": { type: "api_key", key: "x" } }));
	writeFileSync(`${A}/models.json`, readFileSync(`${S}/models.json`, "utf8").replace("http://127.0.0.1:8000", base));
	writeFileSync(`${HOME}/bin/pi`, `#!/bin/sh\nPATH="\${PATH#*:}"; export PATH="$PATH:${HOME}/bin"; exec pi "$@"\n`);
	hello.length = 0; log = ""; p = run();
	try {
		await until(() => hello.length);
		const id = "Qwen3.6-35B-A3B-oQ3.5e-mtp", name = JSON.parse(readFileSync(`${S}/models.json`, "utf8")).providers.omlx.models[0].name;
		const models = JSON.parse(readFileSync(`${S}/settings.json`, "utf8")).enabledModels;
		posts.length = 0; say("!model"); await until(() => posts.at(-1)?.components);
		click(posts.at(-1).components.flatMap((r) => r.components)[models.indexOf(`omlx/${id}`)].custom_id);
		chk("本物の pi を、予備のモデルに替える", await until(() => said(`モデル: ${name}`), 60_000), [log, posts]);
		say("やあ");
		chk("本物の pi が、サーバーの設定で oMLX に聞いて答える", await until(() => said("本物の pi の答え"), 60_000), [log, posts.at(-1)]);
		const a = asked[0] ?? {};
		chk("モデルと、考える指定を oMLX の形で送る", a.model === id && a.chat_template_kwargs?.enable_thinking === true && a.messages[0].role === "system" && a.max_tokens <= 16384, { ...a, messages: 0, tools: 0 });
	} finally { p.kill(); await ended(p); }
} else console.log("省いた 本物の pi を Discord から使う検査（pi が無い）");
server.closeAllConnections(); server.close();
process.exit(fail);
