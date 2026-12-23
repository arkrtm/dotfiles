/**
 * remember: compaction（自動でも /compact でも）の要約を tinymemory に残し、ほかのセッションや Claude Code・Codex からも読めるようにする。
 * 文脈が埋まったら pi が自分で要約に替えて続けるので、clear して引き継ぐ仕組みは要らない。始めるときの記憶は pi-tinymemory が入れる。
 * サブエージェントと pi -p（画面が無い）では何もしない。
 */
import { spawnSync } from "node:child_process";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

export default function remember(pi: ExtensionAPI) {
	pi.on("session_compact", (event, ctx) => {
		if (!ctx.hasUI) return;
		const env = { ...process.env };
		delete env.CLAUDECODE; // Claude Code の端末から起動しても、記憶の出所を Claude Code にしない
		delete env.CLAUDE_CODE_SESSION_ID;
		// 題はセッションごとに同じにする（tinymemory は、題が同じなら新しい方だけを出す）
		const title = `pi の作業: ${pi.getSessionName() ?? ctx.sessionManager.getSessionId().slice(-8)}`;
		const r = spawnSync("tinymemory", ["save", "--type", "session", "--title", title], {
			cwd: ctx.cwd,
			env,
			input: event.compactionEntry.summary,
			encoding: "utf8",
			timeout: 10_000,
		});
		if (r.status !== 0) {
			ctx.ui.notify(`要約を tinymemory に保存できない: ${r.error?.message ?? (r.stderr || `終了コード ${r.status}`)}`, "warning");
		}
	});
}
