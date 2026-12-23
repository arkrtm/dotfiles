// 本物の pi を RPC で動かし、偽のモデルのサーバーにつなぐ（ネットワーク無し・課金なし）。引数: 拡張を置いた HOME の作業ディレクトリ
// 確かめること: handoff（保存 → 新しいセッション → 続きの指示）、保存の失敗では clear しない、予約の後の入力で取り消す、文脈の合図、git push を止める、許可していない提供元に送らない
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
const HANDOFF = ["handoff", { title: "引き継ぎの題", summary: "引き継ぎの本文", next: "続きの指示" }];

await session("openai/mock", async ({ send, settled }) => {
	reply = (t) => (t.includes("続きの指示") && !t.includes("最初の依頼") ? { text: "続けた" } : { tools: [HANDOFF] });
	send({ type: "prompt", message: "最初の依頼" });
	await settled(2);
	const last = requests.at(-1) ?? "";
	chk("handoff は新しいセッションで続きの指示を送り、前の会話を持ち込まない", requests.length === 2 && last.includes("続きの指示") && !last.includes("最初の依頼"), JSON.stringify(requests).slice(0, 2000));
	chk("続きの指示に、保存した記憶の id が付く", last.includes("tinymemory show 20260101-000000-abcd"), last.slice(-500));
	const s = existsSync(saved) ? readFileSync(saved, "utf8") : "";
	chk("引き継ぎを relay の記憶に保存する", s.includes("--tags relay") && s.includes("引き継ぎの題") && s.includes("引き継ぎの本文"), s);
});

writeFileSync(failing, "");
await session("openai/mock", async ({ send, settled }) => {
	reply = (t) => (t.includes("保存できない") ? { text: "やめた" } : { tools: [HANDOFF] });
	send({ type: "prompt", message: "最初の依頼" });
	await settled(); await sleep(300);
	chk("保存に失敗したら clear せず、エージェントに伝える", requests.length === 2 && requests[1].includes("最初の依頼") && requests[1].includes("保存できない"), JSON.stringify(requests).slice(0, 2000));
});
rmSync(failing);

await session("openai/mock", async ({ send, settled, events }) => {
	reply = (t) => (t.includes("割り込み") ? { text: "割り込みに答えた" } : t.includes('"tool"') ? { text: "x" } : { tools: [HANDOFF, ["bash", { command: "sleep 1" }]] });
	send({ type: "prompt", message: "最初の依頼" });
	await until(() => events.some((e) => e.type === "tool_execution_end" && e.toolName === "handoff"));
	send({ type: "prompt", message: "割り込み", streamingBehavior: "steer" });
	await settled(); await sleep(300);
	chk("予約の後に人が入力したら、clear せずその入力に答える", requests.length === 2 && requests[1].includes("最初の依頼") && requests[1].includes("割り込み"), JSON.stringify(requests).slice(0, 2000));
});

await session("openai/mock", async ({ send, settled }) => {
	reply = (t) => (t.includes("2 回目") ? { text: "x", tokens: 66000 } : { text: "x", tokens: 65000 });
	send({ type: "prompt", message: "1 回目" }); await settled();
	send({ type: "prompt", message: "2 回目" }); await settled(2);
	send({ type: "prompt", message: "3 回目" }); await settled(3);
	const n = (requests.at(-1)?.match(/handoff ツールで引き継ぐ/g) ?? []).length;
	chk("文脈が 60% を超えたら、同じ刻みでは 1 回だけ handoff を促す", n === 1, `回数: ${n}`);
});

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
