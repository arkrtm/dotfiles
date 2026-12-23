/**
 * context: 文脈を軽く保つ。
 *
 * - compact ツール: 区切りで、モデルが自分で書いた要約に会話を置き換えて、そのまま続ける（要約のための呼び出しが要らない）。
 *   人の発言は要約に任せず、そのまま残す。要約の前の詳細は、セッションのファイルを検索すれば読める
 * - 文脈が 120k トークンを超えたら、40k 増えるごとに 1 回だけ compact を促す。使われなくても、埋まれば pi が自分で要約する（settings.json の compaction）
 * - 要約はどちらも tinymemory に残し、ほかのセッションや Claude Code・Codex からも読めるようにする（サブエージェントと pi -p では残さない）
 *
 * billion-context を使わないのは、安全の判定（pi-automode）の要求にも自分の指示とツールを差し込み、pi の要約（と記憶への保存）を止めるため。
 */
import { spawnSync } from "node:child_process";
import { type ExtensionAPI, type ExtensionContext, truncateTail } from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";

const FIRST = 120_000, STEP = 40_000;

/** 残す人の発言。長い貼り付けは頭だけにし、全体では新しい方を優先する */
export function userMessages(entries: { type: string; message?: { role: string; content?: unknown } }[]): string {
	const said = entries.flatMap(({ type, message }) => {
		if (type !== "message" || message?.role !== "user") return [];
		const c = message.content;
		const t = (typeof c === "string" ? c : Array.isArray(c) ? c.map((p) => p.text ?? "").join("\n") : "").trim();
		return t ? [`- ${t.length > 2000 ? `${t.slice(0, 2000)}…（略）` : t}`] : [];
	});
	return truncateTail(said.join("\n"), { maxBytes: 24_000, maxLines: 400 }).content;
}

export default function context(pi: ExtensionAPI) {
	let summary: string | undefined; // compact ツールが受け取った要約。そのターンの終わりに置き換える
	let nudged = 0;

	const remember = (ctx: ExtensionContext, text: string) => {
		if (!ctx.hasUI) return;
		const env = { ...process.env };
		delete env.CLAUDECODE; // Claude Code の端末から起動しても、記憶の出所を Claude Code にしない
		delete env.CLAUDE_CODE_SESSION_ID;
		// 題はセッションごとに同じにする（tinymemory は、題が同じなら新しい方だけを出す）
		const title = `pi の作業: ${pi.getSessionName() ?? ctx.sessionManager.getSessionId().slice(-8)}`;
		const r = spawnSync("tinymemory", ["save", "--type", "session", "--title", title], { cwd: ctx.cwd, env, input: text, encoding: "utf8", timeout: 10_000 });
		if (r.status !== 0) {
			ctx.ui.notify(`要約を tinymemory に保存できない: ${r.error?.message ?? (r.stderr || `終了コード ${r.status}`)}`, "warning");
		}
	};

	pi.registerTool({
		name: "compact",
		label: "Compact",
		description:
			"Replace the conversation so far with a summary you write, then keep working. Use it at a natural boundary (a task is finished, exploration is done) when the context is large and the details are no longer needed. Nothing but your summary and the user's messages stays visible, so write a self-contained one in Japanese: goal, constraints, decisions and why, what is done, current state, next step, and exact file paths, commands and error messages you still need.",
		promptSnippet: "Replace the conversation with your own summary and keep working",
		executionMode: "sequential",
		parameters: Type.Object({ summary: Type.String({ description: "Self-contained summary to continue from" }) }),
		async execute(_id, params) {
			if (params.summary.trim().length < 200) throw new Error("要約が短すぎる。これだけを読んで続きができるように書く");
			summary = params.summary;
			return { content: [{ type: "text", text: "この後、会話を要約に置き換える" }], details: {} };
		},
	});

	pi.on("turn_end", (event, ctx) => {
		if (!summary) return;
		const text = summary, file = ctx.sessionManager.getSessionFile();
		summary = undefined;
		nudged = 0;
		if (event.outcome !== "completed") return;
		remember(ctx, text);
		const said = userMessages(ctx.sessionManager.getBranch());
		const more = file ? `\n\n要約の前の詳細が要るときは、${file} を rg で探す（全体は読まない）。` : "";
		return { entries: [...event.entries, { type: "compaction", summary: `${text}\n\n## ここまでの人の発言（原文）\n\n${said}${more}`, firstKeptEntryId: null }] };
	});

	pi.on("tool_result", (event, ctx) => {
		const tokens = ctx.getContextUsage()?.tokens ?? 0;
		if (tokens < FIRST) nudged = 0;
		if (event.toolName === "compact" || tokens < Math.max(FIRST, nudged + STEP)) return;
		nudged = tokens;
		return { content: [...event.content, { type: "text", text: `（文脈が ${Math.round(tokens / 1000)}k トークンある。作業の区切りなら compact で要約に置き換える。途中なら続けてよい）` }] };
	});

	// pi 自身の要約（自動・/compact）
	pi.on("session_compact", (event, ctx) => {
		nudged = 0;
		if (!event.fromExtension) remember(ctx, event.compactionEntry.summary);
	});
}
