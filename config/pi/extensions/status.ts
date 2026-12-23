/**
 * status: 完了と入力待ちを知らせる。
 *
 * - tmux の中: ウィンドウ名に状態を出し、通知も送る（bin/agent-status）
 * - herdr の中: herdr の拡張（herdr integration install pi）に任せる
 * - どちらでもない端末: デスクトップ通知（OSC 777。Ghostty。ssh の先からも手元に届く）。短い返事では鳴らさない
 */
import { spawn } from "node:child_process";
import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";

const LONG = 10_000;

export default function status(pi: ExtensionAPI) {
	const tmux = !!process.env.TMUX_PANE;
	if (!tmux && process.env.HERDR_ENV === "1") return;
	let started = 0;
	const set = (state: string, message?: string) => (_event: unknown, ctx: ExtensionContext) => {
		if (tmux) {
			if (ctx.hasUI) spawn("agent-status", [state, "pi"], { stdio: "ignore" }).on("error", () => {});
			return;
		}
		if (state === "working") started ||= Date.now();
		if (message && ctx.mode === "tui" && Date.now() - started > LONG) process.stdout.write(`\x1b]777;notify;pi: ${message};${ctx.cwd.replace(/[^ -:<-~]/g, "?")}\x07`);
		if (state === "done") started = 0;
	};
	pi.on("session_start", set("idle"));
	pi.on("agent_start", set("working"));
	pi.on("ui_prompt_start", set("waiting", "入力待ち"));
	pi.on("ui_prompt_end", set("working"));
	pi.on("agent_settled", set("done", "完了"));
	pi.on("session_shutdown", set("idle"));
}
