/**
 * status: 完了と入力待ちを知らせる。
 *
 * - tmux の中: ウィンドウ名に状態を出し、通知も送る（bin/agent-status）
 * - herdr の中: herdr の拡張（herdr integration install pi）に任せる
 * - Windows Terminal: 端末のベル（OSC 777 を出さないため）
 * - どちらでもない端末: デスクトップ通知（OSC 777。Ghostty。ssh の先からも手元に届く）。短い返事では鳴らさない
 */
import { spawn } from "node:child_process";
import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";

const LONG = 10_000;

export default function status(pi: ExtensionAPI) {
	const tmux = !!process.env.TMUX_PANE;
	if (!tmux && process.env.HERDR_ENV === "1") return;
	let started = 0; // 作業を始めた時刻。作業中でなければ 0
	const set = (state: string, ctx: ExtensionContext, message?: string) => {
		if (tmux) {
			if (ctx.hasUI) spawn("agent-status", [state, "pi"], { stdio: "ignore" }).on("error", () => {});
		} else if (message && ctx.mode === "tui" && started && Date.now() - started > LONG) {
			process.stdout.write(process.platform === "win32" ? "\x07" : `\x1b]777;notify;pi: ${message};${ctx.cwd.replace(/[^ -:<-~]/g, "?")}\x07`);
		}
	};
	pi.on("session_start", (_event, ctx) => set("idle", ctx));
	pi.on("agent_start", (_event, ctx) => { started ||= Date.now(); set("working", ctx); });
	pi.on("ui_prompt_start", (_event, ctx) => set("waiting", ctx, "入力待ち"));
	pi.on("ui_prompt_end", (_event, ctx) => set(started ? "working" : "idle", ctx)); // 作業の外でも、コマンドが確認を出す
	pi.on("agent_settled", (_event, ctx) => { set("done", ctx, "完了"); started = 0; });
	pi.on("session_shutdown", (_event, ctx) => set("idle", ctx));
}
