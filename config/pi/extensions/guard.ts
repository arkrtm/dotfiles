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
import { spawnSync, type SpawnSyncOptionsWithStringEncoding } from "node:child_process";
import { existsSync, realpathSync } from "node:fs";
import { homedir } from "node:os";
import { isIP } from "node:net";
import { basename, dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

// Fixed issuer formats, complete private PEM blocks and URL passwords only; encoded,
// split, truncated and unlisted secrets or values identified only by field name are excluded.
export function redactSecrets(text: string): string {
	const mark = "[REDACTED]";
	const boundary = /-----(BEGIN|END) ((?:[A-Z0-9]+ )*PRIVATE KEY)-----/g;
	let pending: { start: number; end: number; label: string } | undefined;
	let match: RegExpExecArray | null, last = 0, result = "";
	while ((match = boundary.exec(text))) {
		if (match[1] === "BEGIN") pending = { start: match.index, end: boundary.lastIndex, label: match[2] };
		else if (pending && pending.label === match[2]) {
			if (/[A-Za-z0-9+/]{40}/.test(text.slice(pending.end, match.index))) {
				result += text.slice(last, pending.start) + mark;
				last = boundary.lastIndex;
			}
			pending = undefined;
		}
	}
	text = result + text.slice(last);
	// Find each :// once instead of retrying a potentially huge scheme at every character.
	last = 0; result = "";
	let search = 0, at: number;
	while ((at = text.indexOf("://", search)) !== -1) {
		let start = at;
		while (start > search && /[A-Za-z0-9+.-]/.test(text[start - 1])) start--;
		const scheme = text.slice(start, at);
		search = at + 3;
		if (!/^[A-Za-z][A-Za-z0-9+.-]*$/.test(scheme) || (start > 0 && /[A-Za-z0-9_]/.test(text[start - 1]))) continue;
		// Raw authority is ASCII RFC 3986 characters (except quotes); encode other characters.
		// Angle/brace placeholders terminate the scan unchanged; percent escapes are not decoded.
		let end = search, seenAt = false;
		while (end < text.length && /[A-Za-z0-9._~!$&()*+,;=:%@\[\]-]/.test(text[end])) {
			if (text[end] === ',' && (seenAt || /^[A-Za-z][A-Za-z0-9+.-]*:\/\//.test(text.slice(end + 1)))) break;
			if (text[end] === '@') seenAt = true;
			end++;
		}
		let authority = text.slice(search, end);
		// A complete host:port followed by a field separator wins over ambiguous userinfo.
		const field = /^(?:[A-Za-z0-9._~-]+|\[[0-9A-Fa-f:.]+\]):[0-9]+(?=[&,;])/.exec(authority);
		if (field) { end = search + field[0].length; authority = field[0]; }
		const separator = authority.indexOf("@"), colon = authority.indexOf(":");
		const hostPort = authority.slice(separator + 1).match(/^(\[[0-9A-Fa-f:.]+\]|[A-Za-z0-9._~-]+)(?::[0-9]+)?(?=$|[)\]&,;])/);
		const host = hostPort?.[1];
		if (colon >= 0 && separator > colon + 1 && host && (!host.startsWith("[") || isIP(host.slice(1, -1)) === 6)) {
			const password = authority.slice(colon + 1, separator);
			if (!/^(?:\$[A-Za-z_][A-Za-z0-9_]*|\$[0-9]+|\$env:[A-Za-z_][A-Za-z0-9_]*|\$\([^()]+\)|%[A-Za-z_][A-Za-z0-9_]*%|%[a-zA-Z])$/.test(password)) {
				result += text.slice(last, search + colon + 1) + mark;
				last = search + separator;
			}
		}
		// Resume at the host boundary so a later URL in a separate field is not skipped.
		search = separator >= 0 && hostPort && host && (!host.startsWith("[") || isIP(host.slice(1, -1)) === 6)
			? search + separator + 1 + hostPort[0].length : end;
	}
	text = result + text.slice(last);
	const tokens = /ghs_\d+_[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+|gh[pousr]_[A-Za-z0-9]{36}(?![A-Za-z0-9])|github_pat_[A-Za-z0-9_]{22,}|sk-[A-Za-z0-9_-]{20,}|(?:AKIA|ASIA)[A-Z0-9]{16}(?![A-Z0-9])|xox[a-z]-[A-Za-z0-9_-]{10,}|AIza[A-Za-z0-9_-]{35}(?![A-Za-z0-9_-])|(?:lin_api_|npm_)[A-Za-z0-9]{32,}|glpat-[A-Za-z0-9_-]{20,}/g;
	const sgrEnds = new Set([...text.matchAll(/\x1b\[[0-9;]*m/g)].map((m) => m.index! + m[0].length));
	return text.replace(tokens, (value, offset: number) => {
		const before = text.slice(Math.max(0, offset - 12), offset);
		if (/[A-Za-z0-9_]$/.test(before) && !/(?:\\[nrt]|\\u[0-9a-fA-F]{4})$/.test(before) && !sgrEnds.has(offset)) return value;
		if (value.startsWith('sk-') && !/^sk-(?:proj-|svcacct-|ant-api03-)/.test(value) && !/[A-Z0-9]/.test(value.slice(3))) return value;
		return mark;
	});
}

export const WIN = process.platform === "win32";

/** 使ってよい提供元。anthropic は、従量課金（API・追加利用）になるので入れない。足すときは、送信先の国と、仕事のコードの扱い（学習への利用）を確かめる */
export const ALLOWED_PROVIDERS = ["openai", "openai-codex", "github-copilot"];
/** この端末の中で動くモデルの提供元（config/pi/server/models.json）。宛先がこの端末のときだけ使ってよい */
const LOCAL_PROVIDERS = ["omlx"];

export function isAllowed({ provider, baseUrl }: { provider: string; baseUrl?: string }): boolean {
	if (ALLOWED_PROVIDERS.includes(provider)) return true;
	return LOCAL_PROVIDERS.includes(provider) && /^http:\/\/(127\.0\.0\.1|localhost|\[::1\])(:\d+)?(\/|$)/.test(baseUrl ?? "");
}

// コマンドの位置（行頭・区切り・$( の後）。前に付く環境変数・sudo・command などは飛ばす
const AT = String.raw`(?:^|[;&|(\n\x60{]|\b(?:then|do|else)\s)\s*(?:(?:\w+=\S*|sudo|command|exec|env|time|nohup)\s+)*(?:\S*/)?`;
const DENY: [RegExp, string][] = [
	[new RegExp(`${AT}git(?:\\.exe)?\\s+(?:-[cC]\\s*\\S+\\s+|--?[\\w-]+(?:=\\S+)?\\s+)*push\\b`), "git push は使わない。統合は integrate で行う"],
	[new RegExp(`${AT}gh(?:\\.exe)?\\s+pr\\s+merge\\b`), "gh pr merge は使わない。統合は integrate で行い、PR のマージは人がする"],
	[new RegExp(`${AT}integrate(?:\\.(?:ps1|cmd))?\\s[^;&|\\n]*--human-approved`), "integrate --human-approved は人が実行する。理由を書いて頼む"],
	[new RegExp(`${AT}integrate(?:\\.(?:ps1|cmd))?\\s+setup\\s[^;&|\\n]*--force`), "integrate setup --force は人が端末で実行する"],
];

export function deniedCommand(command: string): string | undefined {
	return DENY.find(([re]) => re.test(command))?.[1];
}

/** Python の文字列に書いたコマンドも、コマンドの位置として見る: os.system('git push')・["git", "push"] */
export function commandsInCode(code: string): string {
	return code.replace(/['"]\s*,\s*['"]/g, " ").replace(/['"]+/g, "\n");
}

/** Windows では、区切りを / にそろえ、Git Bash の /c/… を C:/… に直す */
function slash(p: string): string {
	return WIN ? p.replace(/\\/g, "/").replace(/^\/([a-z])(?=\/|$)/i, "$1:/") : p;
}

export function toPath(p: string, cwd: string): string {
	const abs = resolve(cwd, slash(p.replace(/^@/, "")).replace(/^(~|\$(?:HOME|USERPROFILE)|\$\{(?:HOME|USERPROFILE)\})(?=\/|$)/, () => homedir()));
	try {
		return slash(realpathSync.native(abs)); // リンクの先で判定する。Windows の短い名前（USER~1）と大文字小文字も、本当の名前になる
	} catch {
		return slash(abs);
	}
}

/** 比べるための形。Windows は名前の大文字小文字を区別しない */
const same = (p: string) => (WIN ? slash(p).toLowerCase() : p);

/** ホームの下なら、ホームからのパス。ホームがリンクのとき、toPath はリンクの先を返すので両方と比べる */
function inHome(path: string): string | undefined {
	const p = same(path), home = [homedir(), toPath("~", "/")].map(same).find((h) => p.startsWith(`${h}/`));
	return home && p.slice(home.length + 1);
}

export function isSecret(path: string): boolean {
	const name = basename(same(path));
	if (/^\.env(\..+)?$/.test(name)) return !/^\.env\.(example|sample|template)$/.test(name);
	if (/\.(pem|key|p12|pfx)$/.test(name)) return true;
	return /^(\.ssh|\.aws|\.kube|\.config\/gh|\.config\/pi-discord|appdata\/roaming\/github cli)(\/|$)|^(\.codex\/auth|\.pi\/agent\/(mcp-)?auth|\.claude\/\.credentials)\.json$/.test(
		inHome(path) ?? "",
	);
}

export function isProtected(path: string): boolean {
	return (inHome(path) ?? "").startsWith(".config/integrate/") || /\/(\.git|[^/]+\.git)\/codex-review\//.test(same(path));
}

/** コマンドの語のうち、実在する秘密のファイルを指すもの */
export function secretInCommand(command: string, cwd: string): string | undefined {
	return command.split(/[\s'"`;&|()<>=]+/).find((w) => {
		if (!w || w.startsWith("-")) return false;
		const p = toPath(w, cwd);
		return isSecret(p) && existsSync(p);
	});
}

let bash: string | undefined;
/** Git for Windows の bash.exe。pi が使うものと同じく、git.exe の場所から探す（PATH の bash は WSL のことがある） */
export function gitBash(): string {
	return (bash ??= `${spawnSync("git", ["--exec-path"], { encoding: "utf8", windowsHide: true }).stdout?.replace(/\/(mingw|ucrt|clang)\w*\/[^]*$/, "")}/bin/bash.exe`);
}

/** dotfiles の bin/ のコマンドを動かす。Windows はシェルスクリプトを直接起動できないので、Claude Code のフックと同じ windows/posix/hook に渡す */
export function runBin(name: string, args: string[], options: Omit<SpawnSyncOptionsWithStringEncoding, "encoding">) {
	const o = { ...options, encoding: "utf8" as const, windowsHide: true };
	if (!WIN) return spawnSync(name, args, o);
	const here = dirname(realpathSync(fileURLToPath(import.meta.url))); // リンクの先 = リポジトリの config/pi/extensions
	return spawnSync(gitBash(), [slash(join(here, "../../../windows/posix/hook")), name, ...args], o);
}

function integrateHook(kind: "session-start" | "pre-edit", input: object) {
	return runBin("integrate-hook", [kind], { input: JSON.stringify(input), timeout: 15_000 });
}

export default function guard(pi: ExtensionAPI) {
	let setupNotice = "";

	// tool_result での置換は入れ子の構造化結果を壊すため、確定メッセージだけ変える。
	pi.on("message_end", ({ message }) => {
		if (message.role !== "toolResult" || ["read", "edit", "write"].includes(message.toolName)) return;
		let changed = false;
		const content = message.content.map((block) => {
			if (block.type !== "text") return block;
			const text = redactSecrets(block.text);
			if (text === block.text) return block;
			changed = true;
			return { ...block, text };
		});
		if (changed) return { message: { ...message, content } };
	});

	pi.on("session_start", (_event, ctx) => {
		const hook = integrateHook("session-start", { cwd: ctx.cwd });
		setupNotice = (hook.stdout ?? "").trim();
		if (WIN && hook.error) ctx.ui.notify(`Git Bash を起動できないので、編集の関門（integrate-hook）が効かない: ${hook.error.message}`, "warning");
		// 送信の直前のフックは例外でも止まらないので、宛先そのものを届かない場所にする
		for (const p of new Set(ctx.modelRegistry.getAll().filter((m) => !isAllowed(m)).map((m) => m.provider))) {
			pi.registerProvider(p, { baseUrl: "http://127.0.0.1:9/blocked-by-dotfiles-guard" });
		}
	});

	pi.on("before_agent_start", (event, ctx) => {
		if (ctx.model && !isAllowed(ctx.model)) {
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
