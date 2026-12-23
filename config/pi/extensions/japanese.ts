/**
 * japanese: 応答が日本語でなければ書き直させる（判定は bin/japanese-check。Claude Code の Stop のフックと同じ）。
 * 作業の途中の文は次の返事から直させ、最後の返事は 1 回だけ書き直させる。サブエージェントと pi -p では何もしない。
 */
import { spawnSync } from "node:child_process";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

export default function japanese(pi: ExtensionAPI) {
	let told = false; // 人の発言 1 つにつき 1 回だけ
	pi.on("before_agent_start", () => { told = false; });
	pi.on("turn_end", (event, ctx) => {
		if (told || !ctx.hasUI || event.outcome !== "completed" || event.message.role !== "assistant") return;
		const text = event.message.content.flatMap((c) => (c.type === "text" ? [c.text] : [])).join("\n");
		const env = { ...process.env };
		delete env.CLAUDE_CODE_ENTRYPOINT; // claude -p の中から起動しても効かせる
		const r = spawnSync("japanese-check", { env, input: JSON.stringify({ last_assistant_message: text }), encoding: "utf8", timeout: 5000 });
		if (r.status !== 2) return;
		told = true;
		return { entries: [...event.entries, { type: "custom_message", customType: "japanese", content: r.stderr.trim(), display: false }], continue: true };
	});
}
