#!/bin/sh
# codex-review の受け入れ検査: 偽の codex と claude を PATH の先頭に置き、使い方の誤りは終了コード 2、
# plan は codex exec を読み取り専用の sandbox・effort xhigh で、branch は claude -p を読み取りのツールだけ・effort high（再レビューは medium）で、
# 計画書のパス／<ベース>...HEAD と VERDICT を含むプロンプトで呼ぶこと、plan-pi は codex を呼ばず claude -p を呼び出し元のディレクトリのまま
# 計画書の絶対パスと --add-dir で呼び、REVIEW: DONE で終わらなければ失敗し、結果を保存しないこと、branch は API キーを渡さず、サブスクのログインでなければ・枠が切れたら知らせて止まること、
# branch は結果を <共通ディレクトリ>/codex-review/<日時>-branch-<merge-base>-<HEAD>.md に保存すること、
# 依頼文に「直す」と「参考」の仕分けの規則を含めること、引数なしの branch は integrate setup の base（origin/<base>）と比べ、設定が無ければ 2 で使い方、
# 2 回目からは、同じ merge-base への結果のうち今の HEAD の祖先で最新のものの本文と <その HEAD>...<HEAD> で再レビューを依頼し、無ければ全体。前回を読めなければ止まること、
# rebase の後は range-diff で再レビューし、差分の中身が前回の PASS と同じなら claude を呼ばずに結果を引き継ぐこと
#   sh tests/acceptance/codex.sh      失敗した項目と要約だけ
#   V=1 sh tests/acceptance/codex.sh  通った項目も
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CR="$ROOT/bin/codex-review"
fail=0
ok() { [ -n "${V:-}" ] && echo "ok   $1"; return 0; }
ng() { echo "FAIL $1"; fail=1; }

T=""; trap 'trap "" HUP INT TERM; rm -rf ${T:+"$T"}' EXIT
trap 'exit 1' HUP INT TERM
T="$(trap '' HUP INT TERM; mktemp -d)"
mkdir -p "$T/bin"
# 偽の codex・claude: 引数を 1 行ずつ args に書く。codex は標準入力を stdin に書く（codex exec は標準入力が端末でないと入力の終わりを待つ）。
# claude は依頼文を標準入力で受けるので args に足し、API キーが渡れば key に書き、VERDICT: PASS を返す
cat > "$T/bin/codex" <<SH
#!/bin/sh
echo x >> "$T/codex-called"
for a in codex "\$@"; do printf '%s\n' "\$a"; done > "$T/args"
cat > "$T/stdin"
SH
cat > "$T/bin/claude" <<SH
#!/bin/sh
if [ "\$1" = auth ]; then printf '{\n  "loggedIn": true,\n  "authMethod": "%s",\n  "apiProvider": "firstParty"\n}\n' "\${AUTH-claude.ai}"; exit; fi
for a in claude "\$@"; do printf '%s\n' "\$a"; done > "$T/args"
cat >> "$T/args"
pwd -P > "$T/cwd"
[ -z "\${ANTHROPIC_API_KEY:-}\${ANTHROPIC_AUTH_TOKEN:-}\${CLAUDE_CODE_USE_BEDROCK:-}" ] || echo key > "$T/key"
# LIMIT があれば、枠が切れたときの文だけを返す（終了コードは 0。VERDICT が無い）
if [ -n "\${LIMIT:-}" ]; then echo "You've hit your limit"; exit 0; fi
# DONE があれば、計画のレビューの返答
if [ -n "\${DONE:-}" ]; then printf '指摘なし\nREVIEW: DONE\n'; else printf '指摘なし\nVERDICT: PASS\n'; fi
# MOVE があれば、レビューの途中で HEAD を動かす
[ -z "\${MOVE:-}" ] || git commit -q --allow-empty -m moved
# FAILRC があれば、結果を書いた後に異常終了する
[ -z "\${FAILRC:-}" ] || exit 1
SH
printf '#!/bin/sh\necho "$*" >> "%s/notified"\n' "$T" > "$T/bin/notify"
chmod +x "$T/bin/codex" "$T/bin/claude" "$T/bin/notify"
export PATH="$T/bin:$PATH"
cd "$T" || exit 1
# branch は git のリポジトリの中で使う: main と、そこから 1 コミット進めた作業ブランチ（dev は別のベース）
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
git init -q -b main && git commit -q --allow-empty -m base && git branch dev && git checkout -q -b feature/x && git commit -q --allow-empty -m work
printf '%s\n' bin args stdin key notified x.md err cwd codex-called 'plans dir' nogit out >> .git/info/exclude # 検査の道具は作業ツリーの変更に数えない
exec </dev/null # 偽の codex が呼んだ側の端末を待たないように（標準入力を渡すかは下の echo leaked で確かめる）

for args in "" foo plan "plan missing.md" plan-pi "plan-pi missing.md" branch; do
  # shellcheck disable=SC2086 # 語に分けて渡す
  sh "$CR" $args 2>"$T/err" >/dev/null; rc=$?
  [ "$rc" = 2 ] && grep '^usage:' "$T/err" | grep -qF 'plan-pi <file>' && [ ! -e "$T/args" ] && [ ! -e "$T/codex-called" ] && ok "codex-review ${args:-（引数なし）} は 2 で使い方を出す" || ng "codex-review ${args:-（引数なし）}: rc=$rc err=$(cat "$T/err")"
done

has() { grep -qx -- "$1" "$T/args"; }
# 仕分けの規則（「直す」と「参考」。既存の振る舞いの退行は入力が珍しくても「直す」、要件で変えた振る舞いと対象の環境の外は「参考」）を依頼文に含む
triage() { grep -qF '「直す」と「参考」に分けて' "$T/args" && grep -qF '実際には起こりにくい入力や環境は「参考」' "$T/args" \
  && grep -qF '既存の振る舞いの退行' "$T/args" && grep -qF '入力が珍しくても「直す」' "$T/args" \
  && grep -qF '要件で変えると決めた振る舞い' "$T/args" && grep -qF '対象の環境の外' "$T/args" && grep -qF '書かれていなければ検査が動く環境' "$T/args" \
  && grep -qF '捨てずに「参考」に書く' "$T/args" && grep -qF '具体的な再現（入力・操作 → 誤った結果）を必ず書き' "$T/args"; }
once() { grep -qF '「直す」はこの回ですべて挙げてください' "$T/args"; } # 初回だけ。再レビューは新しく探さない
# 同じ原因の別の例は方式の見直しの 1 件にまとめさせ、次の回はその範囲の全体を確かめさせる（再レビューだけ）
merged() { grep -qF '前回の「直す」と同じ原因（同じ推測の方式から出る、別の形の入力を含む）の別の例が「直す」に当たるときは' "$T/args" \
  && grep -qF '例を並べず、見出しに「方式を変えるか、守る範囲を狭める」とそのまま書いた 1 件にまとめて、原因・該当する箇所・その方式が受け持つ範囲・代表の再現 1 つを書いて' "$T/args" \
  && grep -qF 'その 1 件に個別の例の直し方は書かず、原因が違うものはまとめず、別の「直す」にして' "$T/args" \
  && grep -qF '前回の結果にこのまとめた 1 件があれば、代表の再現だけでなく、その範囲の全体で原因が解消したかを確かめて' "$T/args"; }
# 退行はベースと比べ、推測の処理は書かれた守る範囲と限界に照らさせる（再レビューだけ。初回に足すと、ほかの種類の指摘を見落とした）
based() { grep -qF "(4) の「変更の前」は、いつもベースの $1 です（前回のコミットではありません）" "$T/args" \
  && grep -qF 'ブランチの途中の版より悪くなっただけのものは (4) に入れず、(1)〜(3) に当たるかで決めて' "$T/args" \
  && grep -qF '正解の範囲を閉じられない処理（コマンドの許可の判定、出力の中の鍵を伏せる処理など）は、コードの近くか README に書かれた守る範囲と限界を読んでから分けて' "$T/args" \
  && grep -qF '書かれた限界の中の珍しい例は「参考」' "$T/args" \
  && grep -qF '合意した要件に反するものと、(1)〜(4) に当たるもの（普通の使い方で起こる秘密の漏れ・データの損失など）は、限界と書いてあっても「直す」' "$T/args" \
  && grep -qF '守る範囲の限界が不当に広ければ、(3) の「直す」' "$T/args"; }
# 全体のレビュー: 再レビューの語が無く、仕分けの規則と「直す」が無ければ PASS
full() { once && ! merged && ! grep -qF 守る範囲 "$T/args" && asks high && ! grep -qF '前回の「直す」' "$T/args" && triage && grep -qF '「直す」の指摘がなければ「VERDICT: PASS」' "$T/args"; }
# asks <effort>: claude に、読み取りのツールだけ・尋ねる操作は拒否・ユーザーの設定（フック・プラグイン・許可）と MCP を読まない形で頼む
asks() { has claude && has -p && has "$1" && has Bash,Read,Grep,Glob && has dontAsk && has --restricted && has --strict-mcp-config && has opus; }
# フックを止める（tinymemory の記憶を入れず、計画書だけでレビューさせる）
common() { has codex && has exec && has --sandbox && has read-only && has model_reasoning_effort=xhigh && has features.hooks=false; }
echo plan > "$T/x.md"
echo leaked | sh "$CR" plan x.md; rc=$?
[ "$rc" = 0 ] && common && grep -q 'x.md' "$T/args" && ok "plan は計画書のパスを読み取り専用・effort xhigh で渡す" || ng "plan: rc=$rc $(cat "$T/args" 2>/dev/null)"
has --skip-git-repo-check && ok "plan は git のリポジトリの外でも動く（--skip-git-repo-check）" || ng "plan に --skip-git-repo-check が無い"
triage && once && ok "plan は仕分けの規則を渡す" || ng "plan に仕分けの規則が無い: $(cat "$T/args" 2>/dev/null)"
[ -e "$T/stdin" ] && [ ! -s "$T/stdin" ] && ok "codex に標準入力を渡さない（入力の終わりを待って止まらない）" || ng "codex に標準入力が渡る: $(cat "$T/stdin" 2>/dev/null)"
# plan-pi: pi の計画のレビュー。codex は呼ばず claude に頼む。計画書は呼び出し元と別のディレクトリ（名前に空白）
mkdir -p "$T/plans dir" "$T/.git/codex-review" "$T/nogit"; echo plan > "$T/plans dir/my plan.md"; echo keep > "$T/.git/codex-review/keep.md"
reviews() { ls -A "$T/.git/codex-review"; cat "$T/.git/codex-review/"*; }
before="$(reviews)"
rm -f "$T/args" "$T/codex-called" "$T/key"
ANTHROPIC_API_KEY=k ANTHROPIC_AUTH_TOKEN=k CLAUDE_CODE_USE_BEDROCK=1 DONE=1 sh "$CR" plan-pi "plans dir/my plan.md" >"$T/out" 2>"$T/err"; rc=$?
[ "$rc" = 0 ] && grep -qx '指摘なし' "$T/out" && ok "plan-pi は claude の本文を出して 0 で終わる" || ng "plan-pi: rc=$rc $(cat "$T/out" "$T/err")"
[ ! -e "$T/codex-called" ] && ok "plan-pi は codex を呼ばない" || ng "plan-pi が codex を呼ぶ"
asks high && triage && once && ok "plan-pi は読み取り専用・effort high で、仕分けの規則を渡す" || ng "plan-pi の依頼: $(cat "$T/args" 2>/dev/null)"
[ ! -e "$T/key" ] && ok "plan-pi は API キーやクラウド経由の設定を claude に渡さない" || ng "plan-pi: claude に API キーが渡る"
add="$(sed -n '/^--add-dir$/{n;p;}' "$T/args")"
[ -n "$add" ] && [ "$(cd "$add" && pwd -P)" = "$(cd "$T/plans dir" && pwd -P)" ] && sed -n '/^--add-dir$/{n;n;p;}' "$T/args" | grep -q '^--' \
  && ok "plan-pi は計画書のディレクトリだけを --add-dir で渡し、後ろに別のオプションを置く" || ng "--add-dir: $(cat "$T/args" 2>/dev/null)"
grep -qF "$add/my plan.md" "$T/args" && grep -qF '読めなければ、REVIEW: DONE を書かず' "$T/args" \
  && ok "plan-pi は計画書の絶対パスと、読めなければ REVIEW: DONE を書かない指示を渡す" || ng "plan-pi の依頼文: $(cat "$T/args" 2>/dev/null)"
# Windows の claude は MSYS の /c/... を読めないので、依頼文のパスは C:/... の形
if command -v cygpath >/dev/null 2>&1; then
  case "$add" in [A-Za-z]:/*) ok "plan-pi のパスは Windows の形" ;; *) ng "plan-pi のパスが Windows の形でない: $add" ;; esac
fi
[ "$(cat "$T/cwd")" = "$(pwd -P)" ] && ok "plan-pi は呼び出し元のディレクトリで claude を起動する" || ng "plan-pi の起動場所: $(cat "$T/cwd")"
# pistop <説明> <環境変数>…: 失敗は終了コード 1・stderr・notify
pistop() {
  pd="$1"; shift; rm -f "$T/notified"
  env "$@" sh "$CR" plan-pi "plans dir/my plan.md" >/dev/null 2>"$T/err"; rc=$?
  [ "$rc" = 1 ] && [ -s "$T/err" ] && [ -s "$T/notified" ] && ok "plan-pi: ${pd}は知らせて失敗する" || ng "plan-pi ${pd}: rc=$rc $(cat "$T/err")"
}
rm -f "$T/args"
pistop 未ログイン AUTH=none DONE=1
pistop "API キーのログイン" AUTH=api_key DONE=1
[ ! -e "$T/args" ] && ok "plan-pi はサブスクのログインでなければ頼まない" || ng "plan-pi がログインなしで頼む"
pistop 異常終了 FAILRC=1 DONE=1
pistop 枠切れ LIMIT=1 DONE=1
pistop "REVIEW: DONE の無い返答" DONE=
[ ! -e "$T/codex-called" ] && ok "plan-pi は失敗しても codex で代用しない" || ng "plan-pi が失敗の後に codex を呼ぶ"
[ "$(reviews)" = "$before" ] && ok "plan-pi は codex-review/ の結果を変えない" || ng "plan-pi が結果を変える: $(reviews)"
# git の外でも、止まる理由だけを出す
(cd "$T/nogit" && GIT_CEILING_DIRECTORIES="$T" && export GIT_CEILING_DIRECTORIES && ! git rev-parse 2>/dev/null && AUTH=none sh "$CR" plan-pi "../plans dir/my plan.md" 2>"$T/err"); rc=$?
[ "$rc" = 1 ] && ! grep -q 'fatal' "$T/err" && ok "plan-pi は git の外で止まっても git のエラーを出さない" || ng "git の外: rc=$rc $(cat "$T/err")"
rm -rf "$T/.git/codex-review"

rm -f "$T/args"; ANTHROPIC_API_KEY=k ANTHROPIC_AUTH_TOKEN=k CLAUDE_CODE_USE_BEDROCK=1 sh "$CR" branch main
[ ! -e "$T/key" ] && ok "branch は API キーやクラウド経由の設定を claude に渡さない（従量課金にしない）" || ng "claude に API キーが渡る"
asks high && grep -qF "$(git merge-base main HEAD)...$(git rev-parse HEAD)" "$T/args" && grep -q 'VERDICT: PASS' "$T/args" \
  && ok "branch は <merge-base>...<HEAD> を SHA で固定して VERDICT と渡す" || ng "branch: $(cat "$T/args" 2>/dev/null)"
full && ok "branch の初回は全体のレビューを、仕分けの規則と「直す」が無ければ PASS で依頼する" || ng "branch の初回: $(cat "$T/args" 2>/dev/null)"
saved="$(ls "$T/.git/codex-review/"*-branch-"$(git merge-base main HEAD)-$(git rev-parse HEAD)".md 2>/dev/null)"
[ "$(printf '%s\n' "$saved" | grep -c .)" = 1 ] && [ "$(tail -n 1 "$saved")" = 'VERDICT: PASS' ] \
  && ok "branch は結果を codex-review/<日時>-branch-<merge-base>-<HEAD>.md に保存する" || ng "branch の結果の保存: $(ls -R "$T/.git/codex-review" 2>&1)"
rm -f "$T/args"; sh "$CR" branch dev
grep -q 'dev との差分' "$T/args" && ok "branch <ベース> はそのベースを使う" || ng "branch dev: $(cat "$T/args" 2>/dev/null)"

# Claude が結果を書いた後に異常終了したら、結果を残さない（統合に使わせない）
rm -rf "$T/.git/codex-review"; FAILRC=1 sh "$CR" branch main 2>"$T/err"; rc=$?
stopped() { [ "$rc" != 0 ] && [ -z "$(ls -A "$T/.git/codex-review" 2>/dev/null)" ] && [ -s "$T/notified" ]; }
stopped \
  && ok "Claude が異常終了したら知らせて止まり、結果を残さない" || ng "異常終了: rc=$rc $(ls -A "$T/.git/codex-review" 2>&1)"
# 枠が切れて VERDICT の無い文だけが返ったら（終了コード 0 でも）、結果にしない
rm -f "$T/notified"; LIMIT=1 sh "$CR" branch main >/dev/null 2>"$T/err"; rc=$?
stopped && grep -qF "hit your limit" "$T/err" && ok "枠が切れたら、理由を知らせて止まる" || ng "枠切れ: rc=$rc $(cat "$T/err")"
# サブスクのログインでなければ（API キーのログイン・未ログイン）、claude に頼まずに止まる
for a in api_key third_party none ""; do
  rm -f "$T/notified" "$T/args"; AUTH="$a" sh "$CR" branch main 2>"$T/err"; rc=$?
  stopped && [ ! -e "$T/args" ] && ok "authMethod が ${a:-空} なら、頼まずに止まる" || ng "authMethod=$a: rc=$rc $(cat "$T/err")"
done
# 未コミットの変更があると、レビューする内容がコミットと違うので実行しない
git config status.showUntrackedFiles no
echo dirty > d; rm -f "$T/args"; sh "$CR" branch main 2>"$T/err"; rc=$?
[ "$rc" != 0 ] && [ ! -e "$T/args" ] && ok "未追跡のファイルがあれば branch のレビューをしない（status.showUntrackedFiles=no でも）" || ng "未追跡のファイル: rc=$rc $(cat "$T/err")"
rm -f d; git config --unset status.showUntrackedFiles
# レビューの途中で HEAD が変わったら、結果を元のコミットの名前で残さない
rm -rf "$T/.git/codex-review"; h0="$(git rev-parse HEAD)"
MOVE=1 sh "$CR" branch main 2>"$T/err"; rc=$?
[ "$rc" != 0 ] && ! ls "$T/.git/codex-review/"*"-$h0.md" >/dev/null 2>&1 \
  && ok "レビューの途中で HEAD が変わったら結果を保存しない" || ng "途中で HEAD が変わった: rc=$rc $(ls "$T/.git/codex-review" 2>&1)"
git reset -q --hard "$h0"

# 2 回目から: 同じ比較元への結果のうち、今の HEAD の祖先で最新のもの（今の HEAD の結果は除く）を前回とし、その本文と <前回の HEAD>...<HEAD> だけを見させる。
# 保存先は codex-review と同じく git に聞く
d="$(git rev-parse --path-format=absolute --git-common-dir)/codex-review"; from="$(git merge-base main HEAD)"
rm -rf "$d"; mkdir -p "$d"
# 前回は「直す」「参考」の分けが無い形の FAIL（分ける前の版で作った結果）
printf '前回の指摘 A\nVERDICT: FAIL\n' > "$d/20000101-000000-branch-$from-$h0.md"
# 共通ディレクトリはほかの worktree と共有する: 別のブランチのもっと新しい結果は使わない
other="$(git commit-tree -p "$from" -m other "$from^{tree}")"
printf '別のブランチの指摘\nVERDICT: PASS\n' > "$d/20991231-235959-branch-$from-$other.md"
git commit -q --allow-empty -m fix; h1="$(git rev-parse HEAD)"
# again <前回の本文の 1 行> <前回の HEAD> <今の HEAD>: 再レビューの依頼（前回の本文を依頼文に入れ、分けが無い前回は仕分け直させる）
again() { grep -qxF "$1" "$T/args" && grep -qF "$2...$3" "$T/args" && ! grep -qF "$from...$3" "$T/args" && ! grep -qF '別のブランチの指摘' "$T/args" \
  && grep -qF '前回の「直す」' "$T/args" && grep -qF '前回の指摘は、先に下の規則で仕分け直してください（前回の「直す」を「参考」に移すなら、規則のどれに当たらないかを書く）' "$T/args" \
  && grep -qF '仕分け直しても「直す」で、直っていないものは、今回の「直す」にもう一度書いて' "$T/args" && based "$from" \
  && triage && ! once && merged && asks medium && grep -qF 'VERDICT: PASS' "$T/args"; }
rm -f "$T/args"; sh "$CR" branch main
again '前回の指摘 A' "$h0" "$h1" && ok "2 回目は前回の本文と <前回の HEAD>...<HEAD> の再レビュー（別のブランチの新しい結果は使わない）" || ng "2 回目: $(cat "$T/args" 2>/dev/null)"
rm -f "$T/args"; sh "$CR" branch main
again '前回の指摘 A' "$h0" "$h1" && ok "同じ HEAD でやり直しても、今の HEAD の結果は前回に使わない" || ng "同じ HEAD でやり直し: $(cat "$T/args" 2>/dev/null)"
git commit -q --allow-empty -m fix2; h2="$(git rev-parse HEAD)"
rm -f "$T/args"; sh "$CR" branch main
again '指摘なし' "$h1" "$h2" && ok "3 回目は、保存された再レビューの結果（祖先で最新）を前回にする" || ng "3 回目: $(cat "$T/args" 2>/dev/null)"
# 最後の行が VERDICT: PASS/FAIL でない結果（空・途中で終わった本文）は前回にしない: より古い VERDICT 付きの祖先の結果で再レビューする
printf 'レビューを完了できませんでした\n' > "$d/20991231-235957-branch-$from-$h1.md"; : > "$d/20991231-235958-branch-$from-$h1.md"
rm -f "$T/args"; sh "$CR" branch main
again '指摘なし' "$h1" "$h2" && ok "最後の行に VERDICT が無い（空を含む）結果は前回にせず、古い VERDICT 付きの結果で再レビューする" || ng "VERDICT 無しの前回: $(cat "$T/args" 2>/dev/null)"
rm -f "$d/20991231-235957-branch-$from-$h1.md" "$d/20991231-235958-branch-$from-$h1.md"
# 「直す」「参考」に分かれた前回でも、今の規則で仕分け直させる
printf '## 直す\n指摘 H\n## 参考\n指摘 R\nVERDICT: FAIL\n' > "$d/20991231-235956-branch-$from-$h1.md"
rm -f "$T/args"; sh "$CR" branch main
again '指摘 H' "$h1" "$h2" && ok "分けのある前回でも、仕分け直しを頼む" || ng "分けのある前回: $(cat "$T/args" 2>/dev/null)"
rm -f "$d/20991231-235956-branch-$from-$h1.md"
# VERDICT 付きの祖先の結果が無ければ全体のレビュー
mkdir -p "$d.keep"; mv "$d"/*-branch-"$from"-"$h0".md "$d"/*-branch-"$from"-"$h1".md "$d.keep/"
printf '本文だけ\n' > "$d/20991231-235957-branch-$from-$h1.md"
rm -f "$T/args"; sh "$CR" branch main
full && grep -qF "$from...$h2" "$T/args" && ok "VERDICT 付きの祖先の結果が無ければ全体のレビュー" || ng "VERDICT 付きが無い: $(cat "$T/args" 2>/dev/null)"
rm -f "$d/20991231-235957-branch-$from-$h1.md"; mv "$d".keep/* "$d/"; rmdir "$d.keep"
# 前回の結果を読めない（ここではディレクトリ）なら、claude を呼ばず、保存もせずに失敗する
mkdir "$d/20991231-235958-branch-$from-$h1.md"; n0="$(ls -A "$d" | wc -l)"
rm -f "$T/args"; sh "$CR" branch main 2>"$T/err"; rc=$?
[ "$rc" != 0 ] && [ ! -e "$T/args" ] && [ "$(ls -A "$d" | wc -l)" = "$n0" ] && ok "前回の結果を読めなければ、claude を呼ばず保存もしない" || ng "前回を読めない: rc=$rc $(cat "$T/err") $(ls -A "$d")"
rmdir "$d/20991231-235958-branch-$from-$h1.md"
# 比較元（merge-base）が変われば、前回の結果があっても全体のレビュー
rm -f "$T/args"; sh "$CR" branch "$h0"
full && grep -qF "$h0...$h2" "$T/args" && ok "比較元が変われば全体のレビュー" || ng "比較元が変わった: $(cat "$T/args" 2>/dev/null)"
# 自分のブランチに無い履歴（別の worktree で作ったブランチなど。reflog に無い）の結果は使わず、全体のレビュー
git checkout -q --no-track -b feature/y "$from"; git commit -q --allow-empty -m rewritten; h3="$(git rev-parse HEAD)"
rm -f "$T/args"; sh "$CR" branch main
full && grep -qF "$from...$h3" "$T/args" && ok "前回の HEAD が祖先にも自分の reflog にも無ければ全体のレビュー" || ng "別のブランチ: $(cat "$T/args" 2>/dev/null)"

# rebase: main が別のファイルで進み、その上に rebase する
# 結果は名前の日時で新しい順を決める。1 秒の中で何度も保存するので、呼ぶたびに進む偽の date を使う
cat > "$T/bin/date" <<SH
#!/bin/sh
echo x >> "$T/.git/ticks"; printf '21000101-%06d\n' "\$(wc -l < "$T/.git/ticks")"
SH
chmod +x "$T/bin/date"
git checkout -q --no-track -b feature/z main; seq 1 20 > f; git add f; git commit -q -m f; z0="$(git rev-parse HEAD)"
rm -f "$T/args"; sh "$CR" branch main
full && ok "新しいブランチの初回は全体のレビュー" || ng "feature/z の初回: $(cat "$T/args" 2>/dev/null)"
adv() { git checkout -q main; echo "$1" > "$1"; git add "$1"; git commit -q -m "$1"; git checkout -q feature/z; }
adv g; git rebase -q main; z1="$(git rev-parse HEAD)"; mb1="$(git rev-parse main)"
rm -f "$T/args"; sh "$CR" branch main > "$T/err"; rc=$?
r="$(ls "$d"/*-branch-"$mb1-$z1".md 2>/dev/null)"
[ "$rc" = 0 ] && [ ! -e "$T/args" ] && [ -n "$r" ] && [ "$(tail -n 1 "$r")" = 'VERDICT: PASS' ] && grep -qF "$z0" "$r" \
  && ok "rebase しただけ（差分が同じ）なら、claude を呼ばず前回の PASS を今の HEAD の結果にする" || ng "rebase だけ: rc=$rc $(cat "$T/args" "$T/err" 2>/dev/null)"
# rebase して中身も変えた（空白だけでも）: range-diff で再レビュー
adv g2; git rebase -q main; sed 's/^7$/7 /' f > f2 && mv f2 f; git commit -q -a --amend --no-edit; z2="$(git rev-parse HEAD)"
rm -f "$T/args"; sh "$CR" branch main
grep -qF "git range-diff $mb1..$z1 $(git rev-parse main)..$z2" "$T/args" && ! once && merged && based "$(git rev-parse main)" && asks medium && grep -qF -- '-+7' "$T/args" && grep -qF '前回の「直す」' "$T/args" \
  && ok "rebase して中身も変えたら（空白だけでも）、range-diff で再レビュー" || ng "rebase と変更: $(cat "$T/args" 2>/dev/null)"
# rebase して修正のコミットを足した: 足したコミットの中身も渡す
adv g4; git rebase -q main; echo 足した修正 > fix.txt; git add fix.txt; git commit -q -m 'add fix'; z2="$(git rev-parse HEAD)"
rm -f "$T/args"; sh "$CR" branch main
grep -qF 'git range-diff' "$T/args" && grep -qxF '+足した修正' "$T/args" && ok "rebase してコミットを足したら、その中身も渡す" || ng "rebase とコミットの追加: $(cat "$T/args" 2>/dev/null)"
# 前回が FAIL なら、差分が同じでも引き継がない
r="$(ls "$d"/*-"$z2".md)"; printf '指摘 Z\nVERDICT: FAIL\n' > "$r"; adv g3; git rebase -q main
rm -f "$T/args"; sh "$CR" branch main
grep -qxF '指摘 Z' "$T/args" && ok "差分が同じでも、前回が FAIL なら再レビューする" || ng "FAIL の後の rebase: $(cat "$T/args" 2>/dev/null)"
# merge で取り込んだ後に中身も変えた: range-diff は merge コミットを見ないので全体
git checkout -q main; echo h > h; git add h; git commit -q -m h; git checkout -q feature/z; git merge -q --no-edit main; echo more >> f; git commit -q -a -m more
rm -f "$T/args"; sh "$CR" branch main
full && ok "merge で取り込んで変えたら全体のレビュー" || ng "merge の後: $(cat "$T/args" 2>/dev/null)"

[ "$fail" = 0 ] && echo "acceptance codex: ok"
[ "$fail" = 0 ]
