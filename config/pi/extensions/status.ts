/** status: tmux のウィンドウ名に状態（作業中・入力待ち・完了）を出す（bin/agent-status）。herdr には herdr の拡張（herdr integration install pi）が伝える */
import { spawn } from "node:child_process";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

export default function status(pi: ExtensionAPI) {
	if (!process.env.TMUX_PANE) return;
	const set = (state: string) => (_event: unknown, ctx: { hasUI: boolean }) => {
		if (ctx.hasUI) spawn("agent-status", [state], { stdio: "ignore" }).on("error", () => {});
	};
	pi.on("session_start", set("idle"));
	pi.on("agent_start", set("working"));
	pi.on("ui_prompt_start", set("waiting"));
	pi.on("ui_prompt_end", set("working"));
	pi.on("agent_settled", set("done"));
	pi.on("session_shutdown", set("idle"));
}
