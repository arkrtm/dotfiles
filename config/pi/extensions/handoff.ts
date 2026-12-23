/**
 * handoff: 文脈を引き継いで続ける（remember → clear → 自動の recall）。pi のプロセスの中で完結するので、herdr の中でも外でも、
 * どこからつないで（ssh・モバイル・RPC）も同じに動く。
 *
 * 1. 文脈が NUDGE_PERCENT か NUDGE_TOKENS を超えたら、エージェントに handoff ツールを促す（10% 刻みに 1 回）
 * 2. handoff ツールは、引き継ぎを tinymemory に保存し（失敗したら clear しない）、続きの指示を予約してターンを終える
 * 3. ターンが終わったら新しいセッションを始め（記憶は pi-tinymemory の session_start が入れる）、続きの指示を送る
 * 予約した後に人が入力したら、続きは取り消す（その入力が引き継ぎに入っていないため）。
 * 間に合わず pi の自動 compaction が走ったときは、その要約を tinymemory にも残す。
 * サブエージェントと pi -p（画面が無い）では何もしない。
 */
import { spawnSync } from "node:child_process";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";

const NUDGE_PERCENT = 60;
// GPT は入力が 272k トークンを超えると単価が上がる。その手前で引き継ぐ
const NUDGE_TOKENS = 240_000;
const CONTINUE = "handoff-continue";

/** 保存した記憶の id を返す。保存できなければ例外 */
export function remember(cwd: string, title: string, body: string): string {
	const env = { ...process.env };
	delete env.CLAUDECODE; // Claude Code の端末から起動しても、記憶の出所を Claude Code にしない
	delete env.CLAUDE_CODE_SESSION_ID;
	const r = spawnSync("tinymemory", ["save", "--type", "session", "--tags", "relay", "--title", title], {
		cwd,
		env,
		input: body,
		encoding: "utf8",
		timeout: 10_000,
	});
	if (r.status !== 0) {
		throw new Error(`tinymemory に保存できない: ${r.error?.message ?? (r.stderr || `終了コード ${r.status}`)}`);
	}
	return r.stdout.match(/\d{8}-\d{6}-[0-9a-f]+/)?.[0] ?? "";
}

export default function handoff(pi: ExtensionAPI) {
	let next: string | undefined;
	let nudged = 0;

	pi.on("session_start", (_event, ctx) => {
		next = undefined;
		nudged = 0;
		if (!ctx.hasUI) return;
		pi.registerTool({
			name: "handoff",
			label: "Handoff",
			description:
				"引き継ぎを長期記憶に保存し、文脈を空にした新しいセッションで続きを自動で始める。文脈が埋まってきたとき、長い作業の区切り、統合の後に次の issue を始めるときに使う。ユーザーの返事を待っているときは使わない。Linear の issue の作業中は、先に issue へ状態と次の手順をコメントする。",
			parameters: Type.Object({
				title: Type.String({ description: "記憶の題。issue の作業なら issue の番号で始める" }),
				summary: Type.String({
					description: "引き継ぎ（Markdown）。したこと・決定と理由・今の状態（ブランチ、worktree、コミット）・次の手順・ハマりどころ",
				}),
				next: Type.String({ description: "新しいセッションに送る続きの指示。それだけ読めば始められるように書く" }),
			}),
			async execute(_id, params, _signal, _onUpdate, toolCtx) {
				const id = remember(toolCtx.cwd, params.title, params.summary);
				next = `${params.next}\n\n（前のセッションからの引き継ぎ。詳細は \`tinymemory show ${id}\`）`;
				return {
					content: [{ type: "text", text: "保存した。このターンの後に、新しいセッションで続ける" }],
					details: { id },
					terminate: true,
				};
			},
		});
	});

	pi.on("turn_end", (_event, ctx) => {
		const u = ctx.getContextUsage();
		if (!ctx.hasUI || next || u?.percent == null || u.tokens == null) return;
		const step = Math.floor(u.percent / 10) * 10;
		if (step < nudged) nudged = step; // compaction などで減ったら、また埋まったときに促す
		if ((u.percent < NUDGE_PERCENT && u.tokens < NUDGE_TOKENS) || step <= nudged) return;
		nudged = step;
		pi.sendMessage(
			{
				customType: "handoff-nudge",
				content: `文脈を ${Math.round(u.percent)}%（${Math.round(u.tokens / 1000)}k トークン）使っている。区切りのよいところで handoff ツールで引き継ぐ`,
				display: true,
			},
			{ deliverAs: "steer", triggerTurn: false },
		);
	});

	pi.on("input", (event, ctx) => {
		if (next && event.source !== "extension") {
			next = undefined;
			ctx.ui.notify("入力があったので、handoff の続きを取り消した（引き継ぎは保存済み）", "warning");
		}
		return { action: "continue" };
	});

	pi.on("agent_settled", (event) => {
		if (!next) return;
		if (event.aborted) next = undefined;
		else pi.sendUserMessage(`/${CONTINUE}`, { expandPromptTemplates: true });
	});

	pi.registerCommand(CONTINUE, {
		description: "handoff ツールが予約した続きを、新しいセッションで始める（自動で呼ばれる）",
		handler: async (_args, ctx) => {
			const text = next;
			next = undefined;
			if (!text) return ctx.ui.notify("予約された続きが無い。/handoff で引き継ぐ", "warning");
			await ctx.newSession({
				parentSession: ctx.sessionManager.getSessionFile(),
				withSession: async (fresh) => {
					await fresh.sendUserMessage(text);
				},
			});
		},
	});

	pi.registerCommand("handoff", {
		description: "今の作業を引き継いで、文脈を空にして続ける",
		handler: async (args) => {
			pi.sendUserMessage(`handoff ツールで、今の作業を引き継いで続ける。${args}`, { deliverAs: "followUp" });
		},
	});

	pi.on("session_compact", (event, ctx) => {
		if (!ctx.hasUI) return;
		try {
			remember(ctx.cwd, `自動 compaction の要約: ${pi.getSessionName() ?? "無題"}`, event.compactionEntry.summary);
		} catch (e) {
			ctx.ui.notify(String(e), "warning");
		}
	});
}
