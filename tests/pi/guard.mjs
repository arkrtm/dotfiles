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
// cd・-C の行き先と、秘密の名前に見える glob も見る。検索の式・掛け算・heredoc は止めない
mkdirSync(`${w}/[id]`, { recursive: true });
writeFileSync(`${w}/[id]/.env`, "x");
for (const [c, secret, cwd = w] of [
	["cd w && cat .env", true, h], ["cd ~/w; head -5 .env", true, h], ["cd ~ && cd w && rg . .env", true, h], ["(cd 'w' && cat a.pem)", true, h], ["cd -- w && rg . .env", true, h], ["git -C w diff --no-index ok.txt .env", true, h],
	["cat .env*", true], ["cat w/.env*", true, h], ["cat *.pem", true], ["cat ~/.ssh/id*", true], ["cat ~/.ssh/id_*", false], ["cat ~/.ssh/*", true], ["bash -c 'cat .env*'", true], ['rg "\\"KEY" .env* | rg "x"', true], ["cat .env{,.example}", true],
	["rg . '[id]/.env'", true], ["rg . .env", true, `${w}/[id]`], ["cat .env*", true, `${w}/[id]`],
	["cd w && cat ok.txt .env.example", false, h], ["cat ok*", false], ["cat *.txt", false], ["ls none/*", false], ["cd none && cat .env", false, h], ["cat *.pem", false, h],
	["rg 'import .* from' ok.txt", false], ['rg "href=\\".*" ok.txt', false], ['rg "\\"name\\": \\".*\\"" ok.txt', false], ["git log | sed 's/ .*//'", false], ["print(2 * 3)", false], ["python - <<'EOF'\nprint(2 * 3)\nEOF", false], ["echo $((2 * 3))", false],
	[`${"cd ../w && cd . && cd [id] && cd .. && ".repeat(10)} rg . ok.txt`, false],
]) eq(`移動と glob の秘密=${secret}: ${c.slice(0, 60)}`, Boolean(g.secretInCommand(c, cwd)), secret);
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
