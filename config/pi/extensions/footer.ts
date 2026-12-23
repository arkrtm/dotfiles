/**
 * footer: 画面の下の 2 行。Claude Code のステータスライン（config/claude/statusline.sh）と同じ並び・アイコン・色にする。
 *
 * 1 行目: モデルと thinking → 場所 → ブランチと、まだコミットしていない行数 → セッションの名前
 * 2 行目: 文脈（分母はモデルの窓でなく、pi が要約を始めるところ）→ ChatGPT の枠の 5 時間・週 → ほかの拡張の状態
 *
 * 枠は Codex の CLI と同じ公式の窓口に、pi のログインで聞く（ほかには送らない）。公開された API ではないので、読めなければ出さないだけにする。
 * 既製の package は、同じことに 1 万行前後あるので使わない。
 */
import { execFile } from "node:child_process";
import { readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { type ExtensionAPI, type ExtensionContext, getAgentDir, type Theme } from "@earendil-works/pi-coding-agent";
import { truncateToWidth, visibleWidth } from "@earendil-works/pi-tui";

const USAGE = "https://chatgpt.com/backend-api/wham/usage";
const ICON = { model: "\uec81", dir: "\uf07b", branch: "\ue0a0", ctx: "\uf1c0", h5: "\uf017", d7: "\uf073", reset: "\uf021" }; // Nerd Fonts 3.5.0 以降

type Limit = { used: number; reset: number };

export default function footer(pi: ExtensionAPI) {
	let limits: { h5?: Limit; d7?: Limit } = {};
	let changed = "", asked = 0, draw = () => {};

	const git = (ctx: ExtensionContext) =>
		execFile("git", ["--no-optional-locks", "diff", "--shortstat", "HEAD"], { cwd: ctx.cwd, timeout: 5000 }, (e, out) => {
			const n = (re: RegExp) => Number(out.match(re)?.[1] ?? 0);
			const [add, del] = e ? [0, 0] : [n(/(\d+) insertion/), n(/(\d+) deletion/)];
			changed = add || del ? `+${add} -${del}` : "";
			draw();
		});

	const quota = async (ctx: ExtensionContext) => {
		if (ctx.model?.provider !== "openai-codex" || Date.now() - asked < 60_000) return;
		asked = Date.now();
		try {
			const token = (await ctx.modelRegistry.getProviderAuth("openai-codex"))?.auth?.apiKey;
			if (!token) return;
			const claim = JSON.parse(Buffer.from(token.split(".")[1], "base64url").toString())["https://api.openai.com/auth"];
			const res = await fetch(USAGE, {
				headers: { Authorization: `Bearer ${token}`, "chatgpt-account-id": claim.chatgpt_account_id },
				redirect: "error",
				signal: AbortSignal.timeout(10_000),
			});
			if (!res.ok) return;
			const { rate_limit: r } = (await res.json()) as { rate_limit?: Record<string, { used_percent: number; limit_window_seconds: number; reset_at: number } | null> };
			const of = (sec: number) => {
				const w = [r?.primary_window, r?.secondary_window].find((x) => x?.limit_window_seconds === sec);
				return w && { used: w.used_percent, reset: w.reset_at * 1000 };
			};
			limits = { h5: of(18_000), d7: of(604_800) };
			draw();
		} catch {} // 前の値を残す
	};

	pi.on("session_start", (_event, ctx) => {
		if (ctx.mode !== "tui") return;
		// 要約を始めるところ = 窓 − reserveTokens（settings.json の compaction）
		let compaction: { reserveTokens?: number; modelOverrides?: Record<string, { reserveTokens?: number }> } = {};
		try { compaction = JSON.parse(readFileSync(join(getAgentDir(), "settings.json"), "utf8")).compaction ?? {}; } catch {}

		ctx.ui.setFooter((tui, theme, data) => {
			draw = () => tui.requestRender();
			const off = data.onBranchChange(() => { git(ctx); draw(); });
			return { dispose: () => { off(); draw = () => {}; }, invalidate() {}, render: (width) => lines(width, theme, data) };
		});
		git(ctx);
		void quota(ctx);

		const lines = (width: number, theme: Theme, data: { getGitBranch(): string | null; getExtensionStatuses(): ReadonlyMap<string, string> }) => {
			const dim = (s: string) => theme.fg("dim", s);
			const m = ctx.model, home = homedir();
			const branch = data.getGitBranch(), name = pi.getSessionName();
			const cwd = ctx.cwd === home || ctx.cwd.startsWith(`${home}/`) ? `~${ctx.cwd.slice(home.length)}` : ctx.cwd;
			const top = [
				`${theme.fg("text", `${ICON.model} ${m?.id ?? "モデルなし"}`)}${m?.reasoning ? ` ${dim(ctx.thinkingLevel)}` : ""}`,
				theme.fg("accent", `${ICON.dir} ${cwd}`),
				...(branch ? [`${theme.fg("customMessageLabel", `${ICON.branch} ${branch}`)}${changed ? ` ${dim(changed)}` : ""}`] : []),
				...(name ? [dim(name)] : []),
			].join("   ");

			const meters = (cells: number) => {
				const meter = (icon: string, pct: number, warn: number, bad: number, note: string) => {
					const p = Math.round(pct), n = Math.min(cells, Math.round((p / 100) * cells));
					const bar = cells ? `${"█".repeat(n)}${"░".repeat(cells - n)} ` : "";
					return `${theme.fg(p >= bad ? "error" : p >= warn ? "warning" : "success", `${icon} ${bar}${p}%`)}${note ? ` ${dim(note)}` : ""}`;
				};
				const limit = (icon: string, l: Limit | undefined, day: boolean) => {
					if (!l || l.reset < Date.now()) return [];
					const d = new Date(l.reset), at = `${d.getHours()}:${String(d.getMinutes()).padStart(2, "0")}`;
					return [meter(icon, l.used, 50, 80, `${ICON.reset} ${day ? `${d.getMonth() + 1}/${d.getDate()} ` : ""}${at}`)];
				};
				const u = ctx.getContextUsage();
				const full = (u?.contextWindow ?? 0) - (compaction.modelOverrides?.[`${m?.provider}/${m?.id}`]?.reserveTokens ?? compaction.reserveTokens ?? 16_384);
				const k = (n: number) => `${Math.round(n / 1000)}k`;
				return [
					...(u && full > 0 ? [u.tokens === null ? dim(`${ICON.ctx} ?/${k(full)}`) : meter(ICON.ctx, (u.tokens / full) * 100, 50, 80, `${k(u.tokens)}/${k(full)}`)] : []),
					...(m?.provider === "openai-codex" ? [...limit(ICON.h5, limits.h5, false), ...limit(ICON.d7, limits.d7, true)] : []),
				].join("   ");
			};
			const low = [10, 5, 0].map(meters).find((s) => visibleWidth(s) <= width) ?? meters(0);
			const status = [...data.getExtensionStatuses()].sort(([a], [b]) => a.localeCompare(b)).map(([, s]) => s.replace(/\s+/g, " ").trim()).filter(Boolean).join(dim(" · "));
			const gap = width - visibleWidth(low) - visibleWidth(status);
			const out = !status ? [top, low] : gap >= 3 ? [top, low + " ".repeat(gap) + status] : [top, low, status];
			return out.map((l) => truncateToWidth(l, width, dim("…")));
		};
	});
	pi.on("turn_end", (_event, ctx) => { if (ctx.mode === "tui") { git(ctx); void quota(ctx); } });
	pi.on("agent_settled", (_event, ctx) => { if (ctx.mode === "tui") { git(ctx); void quota(ctx); } });
	pi.on("model_select", (_event, ctx) => { if (ctx.mode === "tui") void quota(ctx); });
}
