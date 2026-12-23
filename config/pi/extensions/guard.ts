/**
 * guard: Claude Code の settings.json の permissions.deny と PreToolUse のフックに当たる抑止。
 *
 * - 統合は integrate だけ: git push・gh pr merge・integrate --human-approved・integrate setup --force を止める
 * - 秘密のファイル（.env・鍵・~/.ssh など）の読み書き、integrate の設定と codex-review の結果の編集を止める
 * - integrate setup の無いリポジトリでの編集を止める（bin/integrate-hook）
 * - ALLOWED_PROVIDERS に無い提供元には送らない（仕事のコードを、合意していない国・会社のサーバーに出さないため）
 *
 * 抑止であって隔離ではない（pi は起動した人の権限で動く）。Bash は、コマンドの位置の語と、実在するパスの語だけを見る。
 */
import { spawnSync } from "node:child_process";
import { existsSync, realpathSync } from "node:fs";
import { homedir } from "node:os";
import { basename, resolve } from "node:path";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

/** 使ってよい提供元。anthropic は、従量課金（API・追加利用）になるので入れない。足すときは、送信先の国と、仕事のコードの扱い（学習への利用）を確かめる */
export const ALLOWED_PROVIDERS = ["openai", "openai-codex", "github-copilot"];

// コマンドの位置（行頭・区切り・$( の後）。前に付く環境変数・sudo・command などは飛ばす
const AT = String.raw`(?:^|[;&|(\n\x60{]|\b(?:then|do|else)\s)\s*(?:(?:\w+=\S*|sudo|command|exec|env|time|nohup)\s+)*(?:\S*/)?`;
const DENY: [RegExp, string][] = [
	[new RegExp(`${AT}git\\s+(?:-[cC]\\s*\\S+\\s+|--?[\\w-]+(?:=\\S+)?\\s+)*push\\b`), "git push は使わない。統合は integrate で行う"],
	[new RegExp(`${AT}gh\\s+pr\\s+merge\\b`), "gh pr merge は使わない。統合は integrate で行い、PR のマージは人がする"],
	[new RegExp(`${AT}integrate\\s[^;&|\\n]*--human-approved`), "integrate --human-approved は人が実行する。理由を書いて頼む"],
	[new RegExp(`${AT}integrate\\s+setup\\s[^;&|\\n]*--force`), "integrate setup --force は人が端末で実行する"],
];

export function deniedCommand(command: string): string | undefined {
	return DENY.find(([re]) => re.test(command))?.[1];
}

/** Python の文字列に書いたコマンドも、コマンドの位置として見る: os.system('git push')・["git", "push"] */
export function commandsInCode(code: string): string {
	return code.replace(/['"]\s*,\s*['"]/g, " ").replace(/['"]+/g, "\n");
}

export function toPath(p: string, cwd: string): string {
	const abs = resolve(cwd, p.replace(/^@/, "").replace(/^(~|\$HOME|\$\{HOME\})(?=\/|$)/, homedir()));
	try {
		return realpathSync(abs); // リンクの先で判定する
	} catch {
		return abs;
	}
}

/** ホームの下なら、ホームからのパス。ホームがリンクのとき、toPath はリンクの先を返すので両方と比べる */
function inHome(path: string): string | undefined {
	const home = [homedir(), toPath("~", "/")].find((h) => path.startsWith(`${h}/`));
	return home && path.slice(home.length + 1);
}

export function isSecret(path: string): boolean {
	const name = basename(path);
	if (/^\.env(\..+)?$/.test(name)) return !/^\.env\.(example|sample|template)$/.test(name);
	if (/\.(pem|key|p12|pfx)$/.test(name)) return true;
	return /^(\.ssh|\.aws|\.kube|\.config\/gh)(\/|$)|^(\.codex\/auth|\.pi\/agent\/(mcp-)?auth|\.claude\/\.credentials)\.json$/.test(
		inHome(path) ?? "",
	);
}

export function isProtected(path: string): boolean {
	return (inHome(path) ?? "").startsWith(".config/integrate/") || /\/(\.git|[^/]+\.git)\/codex-review\//.test(path);
}

/** コマンドの語のうち、実在する秘密のファイルを指すもの */
export function secretInCommand(command: string, cwd: string): string | undefined {
	return command.split(/[\s'"`;&|()<>=]+/).find((w) => {
		if (!w || w.startsWith("-")) return false;
		const p = toPath(w, cwd);
		return isSecret(p) && existsSync(p);
	});
}

function integrateHook(kind: "session-start" | "pre-edit", input: object) {
	return spawnSync("integrate-hook", [kind], { input: JSON.stringify(input), encoding: "utf8", timeout: 15_000 });
}

export default function guard(pi: ExtensionAPI) {
	let setupNotice = "";

	pi.on("session_start", (_event, ctx) => {
		setupNotice = (integrateHook("session-start", { cwd: ctx.cwd }).stdout ?? "").trim();
		// 送信の直前のフックは例外でも止まらないので、宛先そのものを届かない場所にする
		for (const p of new Set(ctx.modelRegistry.getAll().map((m) => m.provider))) {
			if (!ALLOWED_PROVIDERS.includes(p)) pi.registerProvider(p, { baseUrl: "http://127.0.0.1:9/blocked-by-dotfiles-guard" });
		}
	});

	pi.on("before_agent_start", (event, ctx) => {
		if (ctx.model && !ALLOWED_PROVIDERS.includes(ctx.model.provider)) {
			ctx.ui.notify(`${ctx.model.provider} は許可していない提供元なので送らない（guard.ts の ALLOWED_PROVIDERS）`, "error");
		}
		if (setupNotice) return { systemPrompt: `${event.systemPrompt}\n\n${setupNotice}\n` };
	});

	pi.on("tool_call", (event, ctx) => {
		const input = event.input as { command?: unknown; code?: unknown; path?: unknown };
		const command = typeof input.code === "string" ? commandsInCode(input.code) : input.command; // code は python と codemode
		if (typeof command === "string") {
			const reason = deniedCommand(command);
			if (reason) return { block: true, reason };
			const secret = secretInCommand(command, ctx.cwd);
			if (secret) return { block: true, reason: `秘密のファイルなので使わない: ${secret}` };
		}
		if (typeof input.path !== "string") return;
		const path = toPath(input.path, ctx.cwd);
		if (isSecret(path)) return { block: true, reason: `秘密のファイルなので読み書きしない: ${input.path}` };
		if (event.toolName !== "edit" && event.toolName !== "write") return;
		if (isProtected(path)) return { block: true, reason: `integrate の関門が読むファイルなので編集しない: ${input.path}` };
		const r = integrateHook("pre-edit", { cwd: ctx.cwd, tool_input: { file_path: path } });
		if (r.status === 2) return { block: true, reason: r.stderr.trim() };
	});
}
