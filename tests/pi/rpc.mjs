// 本物の pi を RPC で動かし、偽のモデルのサーバーにつなぐ（ネットワーク無し・課金なし）。引数: 拡張を置いた HOME の作業ディレクトリ
// 確かめること: 文脈が埋まったら要約を記憶に残して自分で続ける、git push を止める、許可していない提供元に送らない
import { spawn } from "node:child_process";
import { existsSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { createInterface } from "node:readline";

const cwd = process.argv[2], agent = `${process.env.HOME}/.pi/agent`;
let fail = 0;
const chk = (name, ok, more = "") => {
	if (!ok) { fail = 1; console.log(`FAIL ${name} ${more}`); } else if (process.env.V) console.log(`ok   ${name}`);
};
const requests = []; // モデルに届いた会話（JSON の文字列）
let reply; // (会話) => { text, tools: [[名前, 引数]], tokens }
const server = createServer((req, res) => {
	let body = "";
	req.on("data", (d) => (body += d)).on("end", () => {
		const text = JSON.stringify(JSON.parse(body).messages);
		requests.push(text);
		const r = reply(text) ?? {};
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
const provider = { baseUrl: `http://127.0.0.1:${server.address().port}/v1`, apiKey: "x", api: "openai-completions", models: [{ id: "mock", contextWindow: 100000, maxTokens: 1000 }] };
writeFileSync(`${agent}/models.json`, JSON.stringify({ providers: { openai: provider, elsewhere: provider } }));

const sleep = (ms) => new Promise((ok) => setTimeout(ok, ms));
async function until(cond) {
	for (let i = 0; i < 200; i++) { if (cond()) return true; await sleep(50); }
	return false;
}
async function session(model, run) {
	requests.length = 0;
	const p = spawn("pi", ["--mode", "rpc", "--offline", "--no-mcp", "--model", model], { cwd, stdio: ["pipe", "pipe", "inherit"] });
	const events = [];
	createInterface({ input: p.stdout }).on("line", (l) => events.push(JSON.parse(l)));
	const send = (o) => p.stdin.write(`${JSON.stringify(o)}\n`);
	const settled = (n = 1) => until(() => events.filter((e) => e.type === "agent_settled").length >= n);
	try { await run({ send, settled, events }); } finally { p.kill(); await new Promise((ok) => (p.exitCode !== null || p.signalCode !== null ? ok() : p.on("exit", ok))); }
}
const saved = `${process.env.HOME}/saved`, failing = `${process.env.HOME}/save-fails`;

// 文脈が埋まったら、作業の途中でも要約に替えて自分で続け、その要約を記憶に残す（記憶に残せなくても続ける）
for (const broken of [false, true]) {
	rmSync(saved, { force: true });
	if (broken) writeFileSync(failing, "");
	await session("openai/mock", async ({ send, settled, events }) => {
		reply = (t) => {
			if (t.includes("要約の本文")) return { text: "続きを終えた" };
			if (t.includes("<conversation>")) return { text: "要約の本文" };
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
		else chk("compaction の要約を記憶に残す", s.includes("--type session") && s.includes("要約の本文"), why);
	});
	rmSync(failing, { force: true });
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
