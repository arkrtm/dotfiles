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
import { existsSync, readdirSync, realpathSync } from "node:fs";
import { homedir } from "node:os";
import { basename, dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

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

/** シェルの {a,b} を開く */
function braces(word: string): string[] {
	const m = /^(.*?)\{([^{}]*,[^{}]*)\}(.*)$/.exec(word);
	return m ? m[2].split(",").flatMap((x) => braces(m[1] + x + m[3])) : [word];
}

/** base から見て、シェルの glob が当たるパス */
function glob(word: string, base: string): string[] {
	const at = slash(word).split("/"), i = at.findIndex((x) => /[*?[]/.test(x));
	if (i < 0) return [toPath(word, base)];
	const dir = toPath(i ? `${at.slice(0, i).join("/")}/` : ".", base);
	try {
		const re = new RegExp(`^${at[i].replace(/[.+^${}()|\\]/g, "\\$&").replace(/\[!/g, "[^").replace(/\*/g, ".*").replace(/\?/g, ".")}$`, WIN ? "i" : "");
		const names = readdirSync(dir).filter((n) => re.test(n) && (n[0] !== "." || at[i][0] === "."));
		return names.flatMap((n) => (i + 1 < at.length ? glob(at.slice(i + 1).join("/"), join(dir, n)) : [toPath(n, dir)]));
	} catch {
		return []; // 読めない場所と、glob として正しくない語
	}
}

/**
 * コマンドの語のうち、実在する秘密のファイルを指すもの。cd・-C の行き先からも探す。
 * expand は、シェルと同じく引用符の外の glob と {} を開く（Python などのコードでは開かない）
 */
export function secretInCommand(command: string, cwd: string, expand = true): string | undefined {
	const QUOTED = "\0"; // 引用符の中にあった印。語を文字どおりに読む
	const marked = command.replace(/'[^']*'|"[^"]*"/g, (q) => q.replace(/[*?[{]/g, `${QUOTED}$&`));
	const bases = new Set([cwd]);
	let before = "";
	for (const word of marked.split(/[\s'"`;&|()<>=]+/)) {
		if (!word || (word.startsWith("-") && word !== "-C")) continue;
		const w = word.replaceAll(QUOTED, ""), open = expand && w === word ? braces(w) : [];
		const paths = [...bases].flatMap((b) => [toPath(w, b), ...open.flatMap((x) => glob(x, b))]);
		if (paths.some((p) => isSecret(p) && existsSync(p))) return w;
		if (/^(cd|pushd|-C)$/.test(before)) for (const p of paths) if (existsSync(p)) bases.add(p);
		before = w;
	}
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
			const secret = secretInCommand(command, ctx.cwd, typeof input.code !== "string");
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
