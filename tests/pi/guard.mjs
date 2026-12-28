// guard.ts の判定（関数だけ。pi は要らない）。引数: guard.ts のパス。HOME は一時ディレクトリ
import { mkdirSync, symlinkSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { pathToFileURL } from "node:url";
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
for (const f of [`${w}/.env`, `${w}/.env.example`, `${w}/a.pem`, `${h}/.ssh/id`, `${h}/.config/gh/hosts.yml`, `${w}/ok.txt`]) writeFileSync(f, "x");
symlinkSync(`${h}/.ssh/id`, `${w}/link`);
for (const [p, secret] of [
	[".env", true], [".env.local", true], ["sub/.env", true], ["a.pem", true], ["~/.ssh/id", true], ["link", true], ["~/.config/gh/hosts.yml", true],
	["~/.codex/auth.json", true], ["~/.pi/agent/auth.json", true], ["~/.config/pi-discord/config.json", true], [".env.example", false], ["ok.txt", false], ["environment.ts", false], ["~/.codex/config.toml", false],
]) eq(`秘密=${secret}: ${p}`, g.isSecret(g.toPath(p, w)), secret);
for (const [c, secret] of [
	["cat .env", true], ["cat < .env", true], ["cp $HOME/.ssh/id /tmp/x", true], ["cat link", true], ["cat .env.example", false], ["jq .key x.json", false], ["ls", false],
]) eq(`コマンドの秘密=${secret}: ${c}`, Boolean(g.secretInCommand(c, w)), secret);
// cd・-C の行き先と、glob・{} の展開の後も見る
for (const [c, secret] of [
	["cd w && cat .env", true], ["cd ~/w; head -5 .env", true], ["cd ~ && cd w && rg . .env", true], ["(cd 'w' && cat a.pem)", true], ["git -C w diff --no-index ok.txt .env", true],
	["cat w/.env*", true], ["cat w/*.pem", true], ["cat ~/.ssh/i*", true], ["cat ~/.ss?/id", true], ["cat w/.e[n]v", true], ["cat w/{ok.txt,.env}", true], ["cd w && cat .env{,.example}", true],
	["cd w && cat ok.txt .env.example", false], ["cat w/ok*", false], ["cat w/*.txt", false], ["ls none/*", false], ["cd none && cat .env", false], ["rg 'a[' w/ok.txt", false],
]) eq(`移動と展開の後の秘密=${secret}: ${c}`, Boolean(g.secretInCommand(c, h)), secret);
mkdirSync(`${w}/[id]`, { recursive: true });
writeFileSync(`${w}/[id]/.env`, "x");
for (const [c, secret, cwd = w] of [
	["rg 'import .* from' ok.txt", false], ['rg "a .*" ok.txt', false], ["git log | sed 's/ .*//'", false], ["rg . '.env'", true], ['cat ".env"*', true],
	["rg . '[id]/.env'", true], ["cat [id]/.env", true], ["rg . .env", true, `${w}/[id]`], ["cat .e*", true, `${w}/[id]`], ["cd -- [id] && rg . .env", true],
	[`${"cd ../w && cd . && cd [id] && cd .. && ".repeat(10)} rg . ok.txt`, false],
]) eq(`引用符・[ ]・多い cd=${secret}: ${c.slice(0, 60)}`, Boolean(g.secretInCommand(c, cwd)), secret);
for (const c of ["print(2 * 3)", "re.findall(r'.*', s)"]) eq(`コードは展開しない: ${c}`, g.secretInCommand(c, w, false), undefined);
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
process.exit(fail);
