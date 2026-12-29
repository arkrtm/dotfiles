// 端末の pi と Paseo（bin/pi-paseo）のつなぎを、擬似端末で確かめる。tmux の無い Windows 用（ほかは rpc.mjs の方が細かく見る。Linux でも動く）
// 引数: 作業ディレクトリ、pi-paseo の場所、node-pty を入れたディレクトリ、一時 HOME
import { spawn } from "node:child_process";
import { mkdirSync, readdirSync, readFileSync, realpathSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { createRequire } from "node:module";
import { homedir } from "node:os";
import { join, resolve, sep } from "node:path";

const [cwd, bridge, modules, expectedHome] = process.argv.slice(2), home = process.env.HOME;
if (!cwd || !expectedHome || !home || resolve(homedir()) !== resolve(expectedHome) || resolve(home) !== resolve(expectedHome) || !realpathSync(cwd).startsWith(realpathSync(expectedHome) + sep)) throw new Error("一時 HOME が一致しません");
const agent = join(home, ".pi/agent"), win = process.platform === "win32";
const pty = createRequire(join(modules, "x.js"))("node-pty");
let fail = 0;
const chk = (name, ok, more = "") => { if (!ok) { fail = 1; console.log(`FAIL ${name} ${more}`); } else if (process.env.V) console.log(`ok   ${name}`); };
const sleep = (ms) => new Promise((ok) => setTimeout(ok, ms));
const until = async (cond) => { for (let i = 0; i < 600; i++) { if (cond()) return true; await sleep(50); } return false; };

let replies = 0; // package が発言を足すので、会話の長さではなく、頼まれた回数を返す
const server = createServer((req, res) => {
	req.resume().on("end", () => {
		const send = (delta, finish_reason = null) => res.write(`data: ${JSON.stringify({ id: "x", object: "chat.completion.chunk", created: 1, model: "mock", choices: [{ index: 0, delta, finish_reason }] })}\n\n`);
		res.writeHead(200, { "content-type": "text/event-stream" });
		send({ role: "assistant", content: `返事${++replies}` }); send({}, "stop"); res.end("data: [DONE]\n\n");
	});
});
await new Promise((ok) => server.listen(0, "127.0.0.1", ok));
writeFileSync(join(agent, "models.json"), JSON.stringify({ providers: { openai: { baseUrl: `http://127.0.0.1:${server.address().port}/v1`, apiKey: "x", api: "openai-completions", models: [{ id: "mock", contextWindow: 100000, maxTokens: 1000 }] } } }));

const id = "00000000-0000-7000-8000-0123456789cd", flags = ["--offline", "--no-mcp", "--approve"]; // Windows の一時ディレクトリは本物のホームの下にあり、親の .agents/skills で信頼の確認が出る
function open() {
	const t = { out: "", closed: false };
	const p = pty.spawn(win ? "pi.exe" : "pi", [...flags, "--model", "openai/mock", "--session-id", id], { cwd, cols: 150, rows: 50, env: { ...process.env, PASEO_HOME: "~/.paseo-pty" } });
	p.onData((d) => (t.out += d)); p.onExit(() => (t.closed = true));
	t.type = async (s) => { p.write(s); await sleep(500); p.write("\r"); };
	t.close = async () => { p.kill(); await until(() => t.closed); };
	return t;
}
let tty = open();
chk("端末の pi が開く", await until(() => /mock/.test(tty.out)), tty.out.slice(-800));
await sleep(1000);
await tty.type("one"); chk("端末で返事が出る", await until(() => tty.out.includes("返事1")), tty.out.slice(-800));

const file = readdirSync(join(agent, "sessions"), { recursive: true }).map((f) => join(agent, "sessions", f)).find((f) => f.includes(id));
const app = spawn("node", [bridge, "--mode", "rpc", ...flags, "--session", file], { cwd, stdio: ["pipe", "pipe", "inherit"] }), events = [];
let rest = "";
app.stdout.setEncoding("utf8").on("data", (d) => { const all = (rest + d).split("\n"); rest = all.pop(); for (const l of all) events.push(JSON.parse(l)); });
const send = (o) => app.stdin.write(`${JSON.stringify(o)}\n`), all = () => JSON.stringify(events), settled = (n) => until(() => events.filter((e) => e.type === "agent_settled").length >= n);
send({ id: "p", type: "prompt", message: "アプリから" }); await settled(1);
chk("アプリの発言が端末の pi に届き、返事が両方に出る", await until(() => tty.out.includes("返事2")) && all().includes("返事2"), all().slice(-1500));

// 初回の設定。paseo は、npm が Windows に置くのと同じく sh のスクリプトで代える
mkdirSync(join(home, ".paseo-pty"), { recursive: true });
const config = join(home, ".paseo-pty/config.json"), calls = join(home, "pty-calls");
writeFileSync(config, '{"agents":{"providers":{"other":{"env":{"K":"keep"}}}}}');
writeFileSync(join(home, "bin/paseo"), '#!/bin/sh\necho "$*" >> "$HOME/pty-calls"\n', { mode: 0o755 });
await tty.type("/paseo");
const read = (f) => { try { return readFileSync(f, "utf8"); } catch { return ""; } };
await until(() => /import /.test(read(calls)));
const set = JSON.parse(read(config)).agents.providers;
chk("/paseo は、pi-paseo を起動できる形で設定し、会話を出す", set.other.env.K === "keep" && set.pi?.command.at(-1).endsWith("pi-paseo") && (set.pi.command[0] === "node") === win && /^daemon start\nreload\nimport .*\.jsonl\n$/.test(read(calls)), `${JSON.stringify(set)} ${read(calls)} ${tty.out.slice(-600)}`);

await tty.close();
send({ id: "q", type: "prompt", message: "閉じた後" }); await settled(2);
chk("端末を閉じた後は、普通の pi で続ける", all().includes("返事3"), all().slice(-1500));
tty = open(); await until(() => /mock/.test(tty.out)); await sleep(4000);
send({ id: "r", type: "prompt", message: "また" }); await settled(3);
chk("端末で開き直すと譲り、つなぎ直す", await until(() => tty.out.includes("返事4")) && all().includes("返事4") && !tty.out.includes("別の pi が開いている"), `${tty.out.slice(-800)} ${all().slice(-800)}`);
const parents = readFileSync(file, "utf8").trim().split("\n").map((l) => JSON.parse(l)).filter((e) => e.type === "message").map((e) => e.parentId);
chk("会話は 1 本のまま", parents.length >= 8 && new Set(parents).size === parents.length, String(parents));
app.stdin.end(); await until(() => app.exitCode !== null);
await sleep(300);
chk("アプリが離れても、端末の pi は動き続ける", !tty.closed);
await tty.close();
process.exit(fail);
