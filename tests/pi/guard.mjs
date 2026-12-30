// guard.ts の判定（関数だけ。pi は要らない）。引数: guard.ts のパス、一時 HOME
import { mkdirSync, symlinkSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { pathToFileURL } from "node:url";
import path from "node:path";
if (!process.argv[3] || path.resolve(homedir()) !== path.resolve(process.argv[3])) throw new Error("一時 HOME が一致しません");
const { cases, sample, raw, masked, begin } = await import('./secrets.mjs');
const g = await import(pathToFileURL(process.argv[2]));
let fail = 0;
const eq = (name, got, want) => {
	if (got !== want) { fail = 1; console.log(`FAIL ${name}: ${got}`); } else if (process.env.V) console.log(`ok   ${name}`);
};
for (const [cmd, deny] of [
	["git push", true], ["git push origin main", true], ["git -C . push", true], ["git -c a=b push -f", true], ["cd x && git push", true],
	["X=1 git push", true], ["(git push)", true], ["/usr/bin/git push", true], ["if true; then git push; fi", true], ["echo a\ngit push", true],
	["gh pr merge 1", true], ["integrate --human-approved", true], ["bin/integrate setup --force --kind pr", true], ["git.exe push", true], ["integrate.ps1 --human-approved", true],
	["git status", false], ["git log --grep push", false], ["git stash push", false], ["git commit -m 'explain git push'", false],
	["integrate", false], ["integrate setup --show", false], ["./integrate.py setup --force", false], ["gh pr view 1", false], ["grep -r 'git push' .", false],
]) eq(`止める=${deny}: ${JSON.stringify(cmd)}`, Boolean(g.deniedCommand(cmd)), deny);

for (const [code, deny] of [
	["os.system('git push')", true], ['subprocess.run(["git", "push", "origin"])', true], ["import x\nx.git(push=1)", false], ["print('explain git push')", false],
]) eq(`code を止める=${deny}: ${code}`, Boolean(g.deniedCommand(g.commandsInCode(code))), deny);

const h = homedir(), w = `${h}/w`;
for (const d of [w, `${h}/.ssh`, `${h}/.config/gh`]) mkdirSync(d, { recursive: true });
for (const f of [`${w}/.env`, `${w}/.env.example`, `${w}/a.pem`, `${h}/.ssh/id`, `${h}/.config/gh/hosts.yml`, `${w}/ok.txt`]) writeFileSync(f, "x", { flag: "wx" });
symlinkSync(`${h}/.ssh/id`, `${w}/link`);
for (const [p, secret] of [
	[".env", true], [".env.local", true], ["sub/.env", true], ["a.pem", true], ["~/.ssh/id", true], ["link", true], ["~/.config/gh/hosts.yml", true],
	["~/.codex/auth.json", true], ["~/.hermes/auth.json", true], ["~/.hermes/logs/agent.log", false], ["~/.pi/agent/auth.json", true], ["~/.config/pi-discord/config.json", true], [".env.example", false], ["ok.txt", false], ["environment.ts", false], ["~/.codex/config.toml", false],
]) eq(`秘密=${secret}: ${p}`, g.isSecret(g.toPath(p, w)), secret);
for (const [c, secret] of [
	["cat .env", true], ["cat < .env", true], ["cp $HOME/.ssh/id /tmp/x", true], ["cat link", true], ["cat .env.example", false], ["jq .key x.json", false], ["ls", false],
]) eq(`コマンドの秘密=${secret}: ${c}`, Boolean(g.secretInCommand(c, w)), secret);
if (process.platform === "win32") {
	const back = (p) => p.replaceAll("/", "\\"), msys = (p) => p.replaceAll("\\", "/").replace(/^([A-Z]):/i, (_, d) => `/${d.toLowerCase()}`);
	for (const p of [back(`${h}/.ssh/id`), msys(`${h}/.ssh/id`), `${h}/.SSH/ID`, "~\\.ssh\\id", ".ENV", "$USERPROFILE/.ssh/id", "~/AppData/Roaming/GitHub CLI/hosts.yml"]) eq(`Windows の秘密: ${p}`, g.isSecret(g.toPath(p, w)), true);
	eq("Windows のコマンドの秘密", Boolean(g.secretInCommand(`cat '${msys(`${h}/.ssh/id`)}'`, w)), true);
	eq("Windows の integrate の設定は守る", g.isProtected(g.toPath("~\\.config\\integrate\\repos\\x", w)), true);
	eq("Windows の普通のファイルは守らない", g.isSecret(g.toPath(back(`${w}/ok.txt`), w)), false);
}
eq("integrate の設定は守る", g.isProtected(`${h}/.config/integrate/repos/x`), true);
eq("レビューの結果は守る", g.isProtected("/r/.git/codex-review/x.md"), true);
eq("ほかは守らない", g.isProtected("/r/src/x.md"), false);
eq("中国の提供元を許可しない", g.ALLOWED_PROVIDERS.some((p) => /kimi|moonshot|zai|qwen|xiaomi|minimax|deepseek|ant-ling|opencode|openrouter/.test(p)), false);
for (const [provider, baseUrl, ok] of [
	["openai", undefined, true], ["elsewhere", "http://127.0.0.1:8000/v1", false], ["omlx", "http://127.0.0.1:8000/v1", true], ["omlx", "http://localhost/v1", true],
	["omlx", "https://example.com/v1", false], ["omlx", "http://127.0.0.1.example.com/v1", false], ["omlx", "http://127.0.0.1:1@example.com/v1", false], ["omlx", undefined, false],
]) eq(`提供元を許可=${ok}: ${provider} ${baseUrl}`, g.isAllowed({ provider, baseUrl }), ok);
const handlers = new Map();
g.default({ on: (name, fn) => handlers.set(name, fn) });
const end = message => handlers.get('message_end')?.({ message });
const image = { type: 'image', data: 'image-data', mimeType: 'image/png' };
const msg = { role: 'toolResult', toolName: 'grep', toolCallId: 'id', isError: true, details: { nested: sample }, content: [{ type: 'text', text: sample }, image, { type: 'text', text: sample }] };
eq('message_end を登録', handlers.has('message_end'), true);
for (const toolName of ['read', 'edit', 'write']) eq(`${toolName} は対象外`, end({ ...msg, toolName }), undefined);
eq('人の ! は対象外', end({ role: 'bashExecution', output: sample }), undefined);
eq('変更のない結果', end({ ...msg, content: [{ type: 'text', text: 'ok' }] }), undefined);
const changed = end(msg)?.message;
eq('複数の text のみ', JSON.stringify(changed), JSON.stringify({ ...msg, content: [{ type: 'text', text: '[REDACTED]' }, image, { type: 'text', text: '[REDACTED]' }] }));
eq('元のブロックは変更しない', msg.content[0].text, sample);
for (const [name, input, expected] of cases) eq(name, g.redactSecrets(input), expected);
eq('stdout 全体', g.redactSecrets(raw), masked);
eq('二重処理', g.redactSecrets(masked), masked);
eq('日本語と複数', g.redactSecrets(`前${sample}、${sample}後`), '前[REDACTED]、[REDACTED]後');
const big = 'a'.repeat(640000) + (begin + '\n').repeat(13000);
const start = performance.now(), out = g.redactSecrets(big + sample), elapsed = performance.now() - start;
eq('未閉じ BEGIN と長い文字列', out === big + '[REDACTED]', true);
eq(`約100万文字 ${elapsed.toFixed(1)}ms`, elapsed <= 1000, true);
console.log(`redact performance: ${elapsed.toFixed(1)}ms`);
process.exit(fail);
