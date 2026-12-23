/**
 * python: 状態の残る Python（変数・import・読み込んだデータが次の呼び出しでも使える）と、.py を編集した直後の ruff。
 * 作業ディレクトリの uv のプロジェクトで動く（無ければ素の Python）。実行してよいかは、bash と同じく guard と auto mode が見る。
 */
import { type ChildProcess, spawn, spawnSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import { type ExtensionAPI, truncateTail } from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";
import { toPath, WIN } from "./guard.ts";

// 1 行 1 件の JSON を読んで実行し、終わりに合図を出す。最後が式ならその値も出す。子プロセスの出力も順番どおり混ざるよう、標準エラーは標準出力に重ねる
const DRIVER = `
import ast, json, os, sys, traceback
os.dup2(1, 2)
src = os.fdopen(os.dup(0), encoding="utf-8")
os.dup2(os.open(os.devnull, os.O_RDONLY), 0)
sys.path.insert(0, "")
g = {"__name__": "__main__"}
for line in src:
    m = json.loads(line)
    try:
        t = ast.parse(m["code"], "<python>")
        last = ast.Expression(t.body.pop().value) if t.body and isinstance(t.body[-1], ast.Expr) else None
        exec(compile(t, "<python>", "exec"), g)
        if last is not None:
            v = eval(compile(last, "<python>", "eval"), g)
            if v is not None: print(repr(v))
    except SystemExit: pass
    except BaseException: traceback.print_exc()
    sys.stdout.flush(); sys.stderr.flush()
    os.write(1, (m["end"] + "\\n").encode())
`;

export default function python(pi: ExtensionAPI) {
	let proc: ChildProcess | undefined;
	const stop = () => {
		// uv の子の Python も一緒に止める
		if (proc?.pid && WIN) proc.exitCode === null && spawnSync("taskkill", ["/T", "/F", "/PID", String(proc.pid)], { windowsHide: true });
		else if (proc?.pid) try { process.kill(-proc.pid, "SIGKILL"); } catch { /* もう終わっている */ }
		proc = undefined;
	};
	pi.on("session_shutdown", stop);

	pi.registerTool({
		name: "python",
		label: "Python",
		description:
			"Run Python in a persistent interpreter (the uv project of the working directory). Variables and imports survive between calls. The value of a final expression is printed. Use it for data analysis, calculations and trying out project code; use bash for shell commands.",
		promptSnippet: "Run Python with state kept between calls",
		executionMode: "sequential",
		parameters: Type.Object({
			code: Type.String({ description: "Python source" }),
			packages: Type.Optional(Type.Array(Type.String(), { description: "Extra packages for this session only (uv --with). Restarts the interpreter and loses its variables" })),
			timeout: Type.Optional(Type.Number({ description: "Seconds (default 120). On timeout the interpreter restarts" })),
			restart: Type.Optional(Type.Boolean({ description: "Start from a clean interpreter" })),
		}),
		async execute(_id, params, signal, _onUpdate, ctx) {
			if (params.restart || params.packages?.length) stop();
			if (!proc) {
				const extra = (params.packages ?? []).flatMap((p) => ["--with", p]);
				proc = spawn("uv", ["run", "--quiet", ...extra, "python", "-u", "-c", DRIVER], {
					cwd: ctx.cwd, stdio: ["pipe", "pipe", "pipe"],
					...(WIN ? { windowsHide: true, env: { ...process.env, PYTHONUTF8: "1" } } : { detached: true }), // Windows の Python は、既定では端末の文字コードで書く
				});
				const started = proc;
				started.stdout?.setEncoding("utf8"); started.stderr?.setEncoding("utf8"); // 読み取りの境目で文字を壊さない
				started.on("close", () => { if (proc === started) stop(); }); // 落ちても、起動した子を残さない。次は新しく始める
			}
			const p = proc, end = `--end-${randomUUID()}--`;
			let out = "";
			const state = await new Promise<string>((done) => {
				const finish = (s: string) => {
					clearTimeout(timer);
					p.stdout?.off("data", read); p.stderr?.off("data", read); p.off("close", closed); p.off("error", failed); signal?.removeEventListener("abort", aborted);
					done(s);
				};
				const read = (d: string) => { out += d; if (out.includes(end)) finish("ok"); };
				const closed = () => finish("Python が終了した（変数は消えた）");
				const failed = (e: Error) => finish(`uv を起動できない: ${e.message}`);
				const aborted = () => finish("中断した（変数は消えた）");
				const timer = setTimeout(() => finish("時間切れで止めた（変数は消えた）"), (params.timeout ?? 120) * 1000);
				p.stdout?.on("data", read); p.stderr?.on("data", read); p.on("close", closed); p.on("error", failed); signal?.addEventListener("abort", aborted);
				p.stdin?.on("error", () => {}); // 終了は close で知る
				p.stdin?.write(`${JSON.stringify({ code: params.code, end })}\n`);
			});
			if (state !== "ok" && proc === p) stop();
			const t = truncateTail(WIN ? out.split(end)[0].replace(/\r\n/g, "\n") : out.split(end)[0]);
			const text = [t.truncated ? `（長いので最後の ${t.outputLines} 行だけ）` : "", t.content.trimEnd() || "（出力なし）", state === "ok" ? "" : state].filter(Boolean).join("\n");
			if (state !== "ok") throw new Error(text);
			return { content: [{ type: "text", text }], details: {} };
		},
	});

	// 直した直後に知らせる（後でまとめて直すより往復が少ない）。ruff の無い端末では何もしない
	pi.on("tool_result", (event, ctx) => {
		const path = (event.input as { path?: unknown }).path;
		if (event.isError || (event.toolName !== "edit" && event.toolName !== "write") || typeof path !== "string" || !/\.pyi?$/.test(path)) return;
		const r = spawnSync("ruff", ["check", "--quiet", "--output-format", "concise", toPath(path, ctx.cwd)], { cwd: ctx.cwd, encoding: "utf8", timeout: 10_000 });
		if (r.status === 1) return { content: [...event.content, { type: "text", text: `ruff:\n${r.stdout.slice(0, 4000)}` }] };
	});
}
