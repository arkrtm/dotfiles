#!/bin/sh
# integrate の受け入れ検査: 一時ディレクトリの bare とクローン、integrate setup の設定（一時 HOME）で、
# 関門を 1 つでも満たさなければ統合しない（終了コード 1、notify のログに理由、bare の最上位のブランチは変わらない）こと、
# 設定が無い・壊れている・remote が違えば統合しないこと、すべて満たせば kind=bare・github は base へ push、
# kind=pr（偽の gh）はブランチを push して base に向けた PR を作るだけでマージしないこと、
# gitleaks（偽で関門の配線を、本物で検出を見る。本物が無ければ省いた）が秘密を見つけたら統合しないこと、
# 取り込み（merge）の衝突の解決で入れた issue 番号・秘密でも統合しないこと、
# kind=pr で PR を出した後に base が進んだら取り込み（git merge）を案内し、取り込んでレビューし直せば PR を作り直さずに push すること、rebase したブランチは強制 push しないこと、チームが PR のブランチを進めたら（Update branch・直接のコミット）テストより先に止めて git merge origin/<ブランチ> を案内すること（kind=pr だけ）
#   sh tests/acceptance/integrate.sh      失敗した項目と要約だけ
#   V=1 sh tests/acceptance/integrate.sh  通った項目も
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fail=0
ok() { [ -n "${V:-}" ] && echo "ok   $1"; return 0; }
ng() { echo "FAIL $1"; fail=1; }
skip() { echo "省いた $1"; }
T=""; trap 'trap "" HUP INT TERM; rm -rf ${T:+"$T"}' EXIT
trap 'exit 1' HUP INT TERM
T="$(trap '' HUP INT TERM; mktemp -d)"
# 本物の gitleaks の実体（mise の shim は一時 HOME では動かないので実体）。HOME と PATH を変える前に取る。無ければ空
GL="$(mise which gitleaks 2>/dev/null || command -v gitleaks 2>/dev/null || true)"
case "$GL" in */mise/shims/*) GL="" ;; esac  # mise で有効でない gitleaks の shim しか無い
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export XDG_STATE_HOME="$T/state" HOME="$T/home"
mkdir -p "$HOME"
LOG="$T/state/agent-notify.log"
# 偽の gh: 呼び出しを gh.log に残す。pr list は開いた PR（$T/pr の url）を出し、pr create は $T/pr を作って url を出す
mkdir -p "$T/bin"
cat > "$T/bin/gh" <<SH
#!/bin/sh
echo "\$*" >> "$T/gh.log"
case "\$1 \$2" in
  "pr list") cat "$T/pr" 2>/dev/null ;;
  "pr create") echo https://github.com/o/r/pull/1 | tee "$T/pr" ;;
esac
exit 0
SH
chmod +x "$T/bin/gh"
# 偽の claude: サブスクでログインしていて、レビューは VERDICT: PASS を返す（codex-review branch が結果を保存する）
cat > "$T/bin/claude" <<'SH'
#!/bin/sh
if [ "$1" = auth ]; then echo '{ "authMethod": "claude.ai" }'; exit; fi
cat >/dev/null; printf '指摘なし\nVERDICT: PASS\n'
SH
chmod +x "$T/bin/claude"
# 偽の gitleaks: 引数を gitleaks.log に足して 0（関門の配線を見る）。本物は $T/realgl の包み（検出を見る 4 つだけ。無ければ作らない）
cat > "$T/bin/gitleaks" <<SH
#!/bin/sh
echo "\$*" >> "$T/gitleaks.log"
SH
chmod +x "$T/bin/gitleaks"
if [ -n "$GL" ]; then
  mkdir -p "$T/realgl"; printf '#!/bin/sh\nexec "%s" "$@"\n' "$GL" > "$T/realgl/gitleaks"; chmod +x "$T/realgl/gitleaks"
fi
export PATH="$ROOT/bin:$T/bin:$PATH"
exec </dev/null

# setup <bare> [kind] [base]: bare の <base>（既定 main）に scripts/check（通る）と tests/ を置き、クローン $T/w で feature/x を切って
# コミット 1 つ。integrate setup で kind（既定はパスに github.com を含めば pr、ほかは bare）・base・test=./scripts/check を設定する
setup() {
  BARE="$1"; B="${3:-main}"
  case "$BARE" in *github.com*) K="${2:-pr}" ;; *) K="${2:-bare}" ;; esac
  cd "$T" && rm -rf "$T/w" "$T/wt" "$T/o" "$BARE" "$T/pr" "$T/gh.log" "$HOME/.config"
  git init -q --bare -b "$B" "$BARE"
  git clone -q "$BARE" "$T/w" 2>/dev/null
  cd "$T/w" || exit 1
  mkdir -p scripts tests
  printf '#!/bin/sh\necho ran >> "%s"\n' "$T/ran" > scripts/check; chmod +x scripts/check
  echo t > tests/t.sh; echo j > tests/日本語.sh
  git add -A && git commit -qm base && git push -q origin "HEAD:$B"
  git checkout -q -b feature/x
  add a 1
  resetup --test ./scripts/check
}
# resetup <setup の引数>: 設定を消して、kind と base は今の K・B で設定し直す
resetup() { rm -rf "$HOME/.config/integrate"; integrate setup --kind "$K" --base "$B" "$@" >/dev/null 2>&1 || ng "integrate setup に失敗: $*"; }
conf() { ls "$HOME"/.config/integrate/repos/*; }
add() { echo "$2" >> "$1"; git add "$1"; git commit -qm "$1"; }
# review <VERDICT> [比較元]: 今のコミットへの codex-review branch の結果（比較元の既定は origin/<base>）
review() {
  d="$(git rev-parse --path-format=absolute --git-common-dir)/codex-review"
  mkdir -p "$d"
  printf '指摘\nVERDICT: %s\n' "$1" > "$d/20260101-000000-branch-$(git rev-parse "${2:-origin/$B}")-$(git rev-parse HEAD).md"
}
logn() { cat "$LOG" 2>/dev/null | wc -l; }
# refused <名前> [integrate の引数]: 終了コード 1、notify のログが増える、bare の <base> が変わらない
refused() {
  name="$1"; shift
  m0="$(git -C "$BARE" rev-parse "$B")"; n0="$(logn)"
  integrate "$@" >/dev/null 2>"$T/err"; rc=$?
  [ "$rc" = 1 ] && [ "$(logn)" -gt "$n0" ] && [ "$(git -C "$BARE" rev-parse "$B")" = "$m0" ] \
    && ok "統合しない: $name" || ng "統合しない: ${name}（rc=$rc $(cat "$T/err")）"
}
# early <名前> [integrate の引数]: refused に加えて、テスト（scripts/check）を実行する前に止まる
early() {
  rm -f "$T/ran"
  refused "$@" </dev/null
  [ ! -e "$T/ran" ] && ok "テストより先に止める: $1" || ng "テストを実行してから止めた: $1"
}
# blocked_line <ファイル> <行>: origin/<base> に戻した上で、ファイル（親のディレクトリも作る）に行を書いてコミットし、レビューを PASS にして、テストより先に止まることを確かめる
blocked_line() {
  git reset -q --hard "origin/$B"; mkdir -p "$(dirname "$1")"; printf '%s\n' "$2" > "$1"; git add "$1"; git commit -qm blocked
  review PASS; early "無効にする記述: $2"
}
# github-pat の形の秘密（このファイルが秘密に見えないよう、引用を分けて組み立てる）
secret="gh""p_k3Jv9QxZ2mW7pL4tR8nB6cY1dF5hS0aEAbCd"
# accepted <名前> [integrate の引数]: 終了コード 0、bare の <base> が HEAD になる
accepted() {
  name="$1"; shift
  integrate "$@" >/dev/null 2>"$T/err"; rc=$?
  [ "$rc" = 0 ] && [ "$(git -C "$BARE" rev-parse "$B")" = "$(git rev-parse HEAD)" ] \
    && ok "統合する: $name" || ng "統合する: ${name}（rc=$rc $(cat "$T/err")）"
}

# advance <ファイル> [行] [ブランチ]: 別のクローンから bare の <ブランチ>（既定 <base>）のファイルに行（既定 2）を足して push する（a は feature/x の a の 1 と衝突する）
advance() { rm -rf "$T/o"; git clone -q -b "${3:-$B}" "$BARE" "$T/o" 2>/dev/null && (cd "$T/o" && add "$1" "${2:-2}" && git push -q origin "HEAD:${3:-$B}"); }
# merged <行>: origin/<base> を取り込み、a の衝突を「1・2・<行>」で解決してコミットする（レビューはしない）
merged() { git fetch -q; git merge -q --no-edit "origin/$B" >/dev/null 2>&1; printf '1\n2\n%s\n' "$1" > a; git add a; git commit -q --no-edit; }

# ---- 今のコミットへの、origin/main との差分のレビューが PASS でなければ通さない
setup "$T/r.git"
early "レビューが無い"
review FAIL; early "レビューが VERDICT: FAIL"
review PASS; add a 2; refused "レビューの後にコミットを足した"
setup "$T/r.git"; review PASS HEAD; refused "比較元が HEAD（空の差分）のレビューだけ"

# ---- テストや検査を弱める変更は、人の承認（--human-approved）なしでは通さない
setup "$T/r.git"; add x.py 'import os  # noqa'; review PASS; refused "noqa を足した"
setup "$T/r.git"; git config color.ui always; add x.py 'import os  # noqa'; review PASS; refused "色付きの diff の設定でも noqa を見つける"
setup "$T/r.git"; echo '*.py -diff' > .gitattributes; git add .gitattributes; add x.py 'import os  # noqa'; review PASS
refused "差分を出さない属性（-diff）でも noqa を見つける"
setup "$T/r.git"; add tests/test_x.py '@pytest.mark.skip'; review PASS; refused "pytest.mark.skip を足した"
accepted "--human-approved なら無効化の追加も通す" --human-approved
setup "$T/r.git"; add README.md 'skip や noqa の説明'; review PASS; accepted "Markdown の文書の説明は無効化の追加と数えない"
setup "$T/r.git"; git rm -q tests/t.sh; git commit -qm rm; review PASS; early "tests/ のファイルを削除した"
accepted "--human-approved ならテストの削除も通す" --human-approved
setup "$T/r.git"; mkdir archive; git mv tests/t.sh archive/t.sh; git commit -qm mv; review PASS; refused "tests/ のファイルを外へ移した"
setup "$T/r.git"; git rm -q tests/日本語.sh; git commit -qm rm; review PASS; refused "日本語名のテストを削除した"
# test/tests の外でも、命名規則でテストと分かるファイル・ディレクトリの削除は通さない
for f in test_app.py src/app_test.py src/conftest.py src/app_test.go web/a.test.ts web/a.spec.js web/__tests__/a.js spec/a_spec.rb; do
  setup "$T/r.git"; mkdir -p "$(dirname "$f")"; echo t > "$f"; git add "$f"; git commit -qm add
  git push -q origin HEAD:main; git fetch -q; git checkout -q -B feature/x origin/main; add a 1
  git rm -q "$f"; git commit -qm rm; review PASS; refused "テストを削除した: $f"
done

# ---- 無効にする記述の各パターン（ほかの言語も）。テストのファイルでなくても止めるものと、テストのファイルだけで止めるもの
setup "$T/r.git"
blocked_line tests/test_x.py '@pytest.mark.xfai''l'
blocked_line tests/test_x.py '@unittest.ski''p("x")'
blocked_line x.py 'x = f()  # type: ignor''e[attr]'
blocked_line x.py 'x = f()  # pyright: ignor''e'
blocked_line x.py '# pylint: disabl''e=C0114'
blocked_line a.rb '# rubocop:disabl''e Style/X'
blocked_line src/a.ts '// @ts-ignor''e'
blocked_line src/a.ts '// @ts-expect-erro''r'
blocked_line src/a.ts '// @ts-nochec''k'
blocked_line src/a.js '// eslint-disabl''e-next-line no-x'
blocked_line main.go 'x() //nolin''t'
blocked_line s.sh '# shellcheck disabl''e=SC2086'
blocked_line src/lib.rs '#[ignor''e]'
blocked_line src/test/java/ATest.java '@Disable''d'
blocked_line src/test/java/ATest.java '@Ignor''e'
blocked_line src/a_test.go '	t.Ski''p("x")'
blocked_line web/a.test.js 'xi''t("a", f)'
blocked_line web/a.test.js 'xdescrib''e("a", f)'
blocked_line web/a.test.js 'xtes''t("a", f)'
blocked_line web/a.test.js 'it.onl''y("a", f)'
blocked_line web/a.test.js 'describe.ski''p("a", f)'
blocked_line web/a.spec.ts 'test.describe.ski''p("a", f)'
blocked_line web/a.test.js 'it.ski''p.each([1])("a", f)'
blocked_line tests/test_y.py 'pytest.ski''p("x")'
# 止めた理由には場所と当たった記述だけを出し、同じ行の秘密は出さない
git reset -q --hard "origin/$B"; printf 'KEY = "%s"  # no''qa\n' "$secret" > x.py; git add x.py; git commit -qm key; review PASS; early "秘密と同じ行の無効にする記述"
! grep -qF "$secret" "$T/err" && grep -qF 'x.py: no''qa' "$T/err" && ok "止めた理由は「ファイル: 記述」だけで、同じ行の秘密を出さない" || ng "止めた理由の出力: $(sed "s/$secret/<秘密>/g" "$T/err")"
# ふつうの行は止めない（テストでないファイル: ふつうの語の skip、Django の only・Mongo の skip・C# の Skip の呼び出し、exit。
# テストのファイルの中でも、テストの道具でないふつうの API の呼び出し）
git reset -q --hard "origin/$B"; mkdir -p src tests
echo 'skip this step' > notes.txt; echo 'rows = Model.objects.onl''y("id")' > src/db.py; echo 'cursor.ski''p(10)' > src/q.js
echo 'sys.exit(1)' > src/run.py; echo 'items.Skip(5)' > src/Q.cs
printf 'rows = Model.objects.onl''y("id")\ncursor.ski''p(10)\n' > tests/test_db.py; git add -A; git commit -qm plain; review PASS
accepted "ふつうの行（skip の語、Django・Mongo・C# の only・skip の呼び出し、exit。テストのファイルの中のふつうの API も）では止めない"

# ---- Linear の issue 番号（チームのキーと数字）は、ブランチ名・コミットメッセージ・各コミットの差分（文書も）にあれば止める。人の承認でも通さない
setup "$T/r.git"; add notes.md 'AR''K-12 の続き'; review PASS; early "文書の差分に issue 番号"
setup "$T/r.git"; echo 2 >> a; git commit -qam "fix: AR""K-7 の続き"; review PASS; early "コミットメッセージに issue 番号"
setup "$T/r.git"; echo 2 >> a; git commit -qam "fix: update" -m "AR""K-7"; review PASS; early "コミットメッセージの行頭に issue 番号"
setup "$T/r.git"; add n.txt 'AR''K-9'; git rm -q n.txt; git commit -qm rm; review PASS; early "issue 番号を足して後で消した（履歴ごと push される）"
setup "$T/r.git"; git branch -m "feature/ar""k-3-x"; review PASS; early "ブランチ名に issue 番号（Linear の小文字のブランチ名）"
setup "$T/r.git"; add notes.txt 'AR''K-12'; review PASS; refused "issue 番号は --human-approved でも通さない" --human-approved
setup "$T/r.git"; add notes.md "AR""K-12 TOKEN=$secret"; review PASS; early "秘密と同じ行の issue 番号"
! grep -qF "$secret" "$T/err" && grep -qF 'notes.md:' "$T/err" && grep -qiF 'AR''K-12' "$T/err" && ok "止めた理由は「場所: 番号」だけで、同じ行の秘密を出さない" || ng "止めた理由の出力: $(sed "s/$secret/<秘密>/g" "$T/err")"
setup "$T/r.git"; add notes.md 'SHA-256 と UTF-8 と ISO-8601、ARK-nn、MAR''K-1'; review PASS
accepted "ふつうの語（SHA-256・UTF-8・ISO-8601・ARK-nn・語の一部）では止めない"

# ---- 取り込み（merge）の衝突の解決で入れた内容も見る（自動の再マージとの差。--diff-merges=remerge）。取り込んだ main の内容では止めない
setup "$T/r.git"; advance a; merged "AR""K-5"; review PASS; early "取り込みの衝突の解決に issue 番号"
setup "$T/r.git"; advance m.txt "AR""K-8"; git fetch -q; git merge -q --no-edit origin/main; review PASS; accepted "取り込んだ main にある issue 番号では止めない（衝突の無い取り込み）"
setup "$T/r.git"; review PASS; mkdir -p "$T/oldgit"
printf '#!/bin/sh\ncase " $* " in *" --diff-merges=remerge "*) exit 129 ;; esac\nexec %s "$@"\n' "$(command -v git)" > "$T/oldgit/git"; chmod +x "$T/oldgit/git"
PATH="$T/oldgit:$PATH" early "git が --diff-merges=remerge を知らない（2.36 より前）"
grep -qF '2.36' "$T/err" && ok "古い git では理由（git 2.36 から）を出して止まる" || ng "古い git の理由: $(cat "$T/err")"

# ---- 秘密（gitleaks）: このブランチのコミットだけを見る。足した秘密・後で消した秘密（履歴ごと push される）は止め、main に前からある秘密では止めない
setup "$T/r.git"; review PASS
nogl="$(printf '%s\n' "$PATH" | tr ':' '\n' | while IFS= read -r d; do [ -x "$d/gitleaks" ] || printf '%s:' "$d"; done)"
PATH="${nogl%:}" early "gitleaks が無い"
grep -q gitleaks "$T/err" && ok "gitleaks が無ければ、それを理由に止まる" || ng "gitleaks が無いときの理由: $(cat "$T/err")"
setup "$T/r.git"; review PASS; f0="$(git rev-parse origin/main)"; integrate >/dev/null 2>&1 # push で origin/main が動くので先に取る
gl_args() { tail -n 1 "$T/gitleaks.log"; } # 最後の呼び出しの引数
gl_args | grep -qF -- "--log-opts=--no-color --diff-merges=remerge $f0..$(git rev-parse HEAD)" && ok "gitleaks に色なし・merge は再マージとの差（--diff-merges=remerge）で origin/<base>..HEAD の範囲を渡す" || ng "gitleaks の引数: $(gl_args)"
gl_args | grep -qF -- --ignore-gitleaks-allow && ok "承認が無ければ gitleaks の行の例外指定を効かせない（--ignore-gitleaks-allow）" || ng "gitleaks の引数: $(gl_args)"
setup "$T/r.git"; review PASS; integrate --human-approved >/dev/null 2>&1
! gl_args | grep -qF -- --ignore-gitleaks-allow && ok "--human-approved なら gitleaks の行の例外指定を効かせる" || ng "gitleaks の引数: $(gl_args)"
setup "$T/r.git"; blocked_line .gitleaksignore '0000:cfg.txt:github-pat:1'; blocked_line sub/.gitleaks.toml '[allowlist]'
if [ -n "$GL" ]; then
  allow='# gitleaks:allo''w'
  setup "$T/r.git"; add cfg.txt "TOKEN=$secret"; review PASS; PATH="$T/realgl:$PATH" early "gitleaks が見つける秘密を足した"
  setup "$T/r.git"; git config color.ui always; add cfg.txt "TOKEN=$secret"; review PASS; PATH="$T/realgl:$PATH" early "色付きの log の設定でも gitleaks が秘密を見つける"
  setup "$T/r.git"; add cfg.txt "TOKEN=$secret"; git rm -q cfg.txt; git commit -qm rm; review PASS; PATH="$T/realgl:$PATH" early "秘密を足して後で消した（履歴ごと push される）"
  # 行の例外指定（gitleaks:allow）は、承認が無ければ効かない: 後のコミットで消しても、Markdown でも
  setup "$T/r.git"; add cfg.txt "TOKEN=$secret $allow"; git rm -q cfg.txt; git commit -qm rm; review PASS
  PATH="$T/realgl:$PATH" early "秘密と例外指定を同じ行に足して後で消した"
  setup "$T/r.git"; add notes.md "TOKEN=$secret $allow"; review PASS; PATH="$T/realgl:$PATH" early "Markdown に秘密と例外指定を足した"
  ! grep -qF "$secret" "$T/err" && ok "gitleaks で止めた理由に秘密を出さない（--redact）" || ng "gitleaks の出力に秘密がある"
  PATH="$T/realgl:$PATH" accepted "--human-approved なら行の例外指定を認める" --human-approved
  setup "$T/r.git"; git checkout -q main; add old.txt "TOKEN=$secret"; git push -q origin HEAD:main; git checkout -q -B feature/x origin/main; add a 1; review PASS
  PATH="$T/realgl:$PATH" accepted "main に前からある秘密では止めない"
  setup "$T/r.git"; advance a; merged "TOKEN=$secret"; review PASS; PATH="$T/realgl:$PATH" early "取り込みの衝突の解決に秘密"
  setup "$T/r.git"; advance s.txt "TOKEN=$secret"; git fetch -q; git merge -q --no-edit origin/main; review PASS
  PATH="$T/realgl:$PATH" accepted "取り込んだ main にある秘密では止めない（衝突の無い取り込み）"
else
  skip "gitleaks が秘密を見つけたら統合しない（gitleaks が無い）"
fi

# ---- main が進んでいたら通さない
setup "$T/r.git"; review PASS
git clone -q "$BARE" "$T/o" 2>/dev/null && (cd "$T/o" && add b 1 && git push -q origin HEAD:main)
refused "main が進んでいる"
grep -qF 'rebase して' "$T/err" && ! grep -qF 'git merge' "$T/err" && ok "kind=bare: main が進んだら rebase を案内し、取り込みは案内しない" || ng "kind=bare: main が進んだときの案内: $(cat "$T/err")"

# ---- 未コミットの変更・main の上・scripts/check が無い／失敗する／追跡ファイルを書き換える
setup "$T/r.git"; review PASS
echo dirty >> a; refused "コミットしていない変更がある"; git checkout -q a
git config status.showUntrackedFiles no; echo x > conftest.py; refused "未追跡のファイルがある（status.showUntrackedFiles=no でも）"
rm -f conftest.py; git config --unset status.showUntrackedFiles
mkdir -p "$T/statusbin"; printf '#!/bin/sh\n[ "$1" = status ] && exit 128\nexec %s "$@"\n' "$(command -v git)" > "$T/statusbin/git"; chmod +x "$T/statusbin/git"
PATH="$T/statusbin:$PATH" refused "git status が失敗する（変更なしと見なさない）"
grep -q 'git status' "$T/err" && ok "git status の失敗を理由に止まる" || ng "git status の失敗で止まっていない: $(cat "$T/err")"
git checkout -q main; refused "main の上で実行した"; git checkout -q feature/x
setup "$T/r.git"; git rm -q scripts/check; git commit -qm rm; review PASS; refused "設定の test のコマンドが無い"
setup "$T/r.git"; printf '#!/bin/sh\necho check-failed-here\nexit 1\n' > scripts/check; git commit -qam fail; review PASS
refused "設定の test が失敗する"
grep -q check-failed-here "$T/err" && ok "テストの失敗の出力を見せる" || ng "テストの失敗の出力が出ない: $(cat "$T/err")"
setup "$T/r.git"; printf '#!/bin/sh\necho x >> a\n' > scripts/check; git commit -qam dirty; review PASS
refused "設定の test が追跡ファイルを書き換える"
setup "$T/r.git"; review PASS; resetup --test false; refused "設定の test が false"

# ---- 設定（integrate setup）が無い・壊れている・remote が origin と違えば統合しない
setup "$T/r.git"; review PASS; rm -rf "$HOME/.config/integrate"; refused "設定が無い"
grep -q 'integrate setup' "$T/err" && ok "設定が無ければ integrate setup を促す" || ng "設定が無いときの案内: $(cat "$T/err")"
setup "$T/r.git"; review PASS; sed -i.bak 's#^remote=.*#remote=/elsewhere/r.git#' "$(conf)"; rm -f "$(conf).bak"; refused "設定の remote が origin と違う"
setup "$T/r.git"; review PASS; echo extra=1 >> "$(conf)"; refused "設定に知らない行がある"
setup "$T/r.git"; review PASS; echo kind=github >> "$(conf)"; refused "設定の kind が重複する"
setup "$T/r.git"; review PASS; sed -i.bak 's#^test=.*#test=#' "$(conf)"; rm -f "$(conf).bak"; refused "設定の test が空"
# scripts/check の決まりは無い: 設定の test だけを走らせる
setup "$T/r.git"; git rm -q scripts/check; printf 'exit 0\n' > run-tests.sh; git add run-tests.sh; git commit -qm runner
resetup --test 'sh run-tests.sh'; review PASS; accepted "scripts/check が無くても設定の test で通す"
setup "$T/r.git"; printf '#!/bin/sh\n[ "$1" = "a b" ]\n' > scripts/check; git commit -qam args
resetup --test 'sh "scripts/check" "a b"'; review PASS; accepted "空白と引用符を含む test をそのまま実行する"
# base=develop の bare: develop へ push し、main は作らない。比較元は origin/develop
setup "$T/d.git" bare develop; review PASS; accepted "base=develop の bare は develop へ push する"
git -C "$BARE" rev-parse -q --verify main >/dev/null && ng "base=develop なのに main ができた" || ok "base=develop では main を作らない"
setup "$T/d.git" bare develop; review PASS
git clone -q "$BARE" "$T/o" 2>/dev/null && (cd "$T/o" && git checkout -q develop && add b 1 && git push -q origin HEAD:develop)
refused "origin/develop が進んでいる"
# kind=github: GitHub のリモートでも PR を作らず base へ push する
setup "$T/github.com/o/g.git" github; review PASS; accepted "kind=github は main へ直接 push する"
[ ! -e "$T/gh.log" ] && ok "kind=github は gh を呼ばない" || ng "kind=github で gh を呼んだ: $(cat "$T/gh.log")"

# ---- 使い方の誤り
setup "$T/r.git"; review PASS
integrate --foo >/dev/null 2>"$T/err"; rc=$?
[ "$rc" = 2 ] && grep -q usage "$T/err" && ok "未知の引数は 2 で使い方を出す" || ng "未知の引数: rc=$rc $(cat "$T/err")"

# ---- codex-review branch（引数なし）は origin/<base> と比べ、integrate はその結果を見つける（ローカルの main は見ない）
setup "$T/r.git"; git branch -f main HEAD; codex-review branch >/dev/null 2>&1
accepted "ローカルの main が origin/main と違っても、codex-review branch（引数なし）の結果で統合する"
setup "$T/d.git" bare develop; codex-review branch >/dev/null 2>&1
accepted "base=develop（ローカルに main が無い）でも、codex-review branch（引数なし）の結果で統合する"

# ---- すべて満たせば bare の base（main）へ push する。worktree の中でも（レビューは共通ディレクトリ）
setup "$T/r.git"; review PASS; accepted "すべて満たす（bare）"
# 差分を取れなければ、無効化の記述が無いとは言えないので通さない（diff --no-color だけ失敗する git）
setup "$T/r.git"; review PASS; mkdir -p "$T/failbin"
printf '#!/bin/sh\ncase " $* " in *" diff --no-color "*) exit 128 ;; esac\nexec %s "$@"\n' "$(command -v git)" > "$T/failbin/git"; chmod +x "$T/failbin/git"
PATH="$T/failbin:$PATH" refused "差分を取れない"
setup "$T/r.git"; git worktree add -q -b feature/wt "$T/wt" && cd "$T/wt" || exit 1; add c 1; review PASS
accepted "worktree の中ですべて満たす"

# ---- kind=pr はブランチを push して base に向けた PR を作るだけ（マージしない）。開いた PR があれば作らない
setup "$T/github.com/o/r.git"; review PASS; m0="$(git -C "$BARE" rev-parse main)"
integrate >"$T/out" 2>"$T/err"; rc=$?
[ "$rc" = 0 ] && [ "$(git -C "$BARE" rev-parse feature/x)" = "$(git rev-parse HEAD)" ] && [ "$(git -C "$BARE" rev-parse main)" = "$m0" ] \
  && ok "GitHub: ブランチを push し、main は変えない" || ng "GitHub: rc=$rc $(cat "$T/err")"
[ "$(grep -c '^pr create' "$T/gh.log")" = 1 ] && ! grep -q '^pr merge' "$T/gh.log" && grep -q 'pull/1' "$T/out" \
  && grep -q -- '^pr create .*--base main' "$T/gh.log" && grep -q -- '^pr list .*--base main' "$T/gh.log" \
  && ok "GitHub: PR を作って url を出し、マージしない" || ng "GitHub: gh の呼び出し: $(cat "$T/gh.log")"
# gh の既定のリポジトリ（GH_REPO・gh repo set-default）に関係なく、PR の対象は origin
[ "$(grep -c -- '--repo github.com/o/r' "$T/gh.log")" = "$(grep -c '^pr ' "$T/gh.log")" ] \
  && ok "GitHub: PR の検索と作成は origin（--repo github.com/o/r。GH_HOST にも従わない）に固定する" || ng "GitHub: gh の呼び出し: $(cat "$T/gh.log")"
add a 2; review PASS; integrate >/dev/null 2>"$T/err"
[ "$(grep -c '^pr create' "$T/gh.log")" = 1 ] && [ "$(git -C "$BARE" rev-parse feature/x)" = "$(git rev-parse HEAD)" ] \
  && ok "GitHub: 開いた PR があれば push だけ" || ng "GitHub: 2 回目: $(cat "$T/gh.log") $(cat "$T/err")"
rm -f "$T/pr"; add a 3; review PASS; integrate >/dev/null 2>"$T/err"
[ "$(grep -c '^pr create' "$T/gh.log")" = 2 ] && ok "GitHub: PR が閉じていれば新しく作る" || ng "GitHub: 閉じた PR: $(cat "$T/gh.log")"
# base=develop の pr: PR の検索と作成の両方が develop に向く。2 回目は PR を作らない
setup "$T/github.com/o/d.git" pr develop; review PASS; integrate >/dev/null 2>"$T/err"; rc=$?
add a 2; review PASS; integrate >/dev/null 2>>"$T/err"
[ "$rc" = 0 ] && [ "$(grep -c '^pr create' "$T/gh.log")" = 1 ] && [ "$(grep -c -- '--base develop' "$T/gh.log")" = "$(grep -c '^pr ' "$T/gh.log")" ] \
  && ok "GitHub: base=develop の PR は検索も作成も develop、2 回目は作らない" || ng "GitHub: base=develop: rc=$rc $(cat "$T/err") $(cat "$T/gh.log")"
# ---- kind=pr で PR を出した後に main が進んだら、git merge origin/main での取り込みを案内して止まる。取り込んで（衝突の解決も）
#      レビューし直せば、PR を作り直さずにブランチを早送りで push する。PR の後に rebase したブランチは強制 push しないので止まる
# pushed <名前>: 終了コード 0、bare の feature/x が HEAD、<base> は変わらない、PR は作り直さない（pr create は 1 回）
pushed() {
  m0="$(git -C "$BARE" rev-parse "$B")"
  integrate >/dev/null 2>"$T/err"; rc=$?
  [ "$rc" = 0 ] && [ "$(git -C "$BARE" rev-parse feature/x)" = "$(git rev-parse HEAD)" ] && [ "$(git -C "$BARE" rev-parse "$B")" = "$m0" ] \
    && [ "$(grep -c '^pr create' "$T/gh.log")" = 1 ] && ok "GitHub: $1" || ng "GitHub: $1: rc=$rc $(cat "$T/err") $(cat "$T/gh.log")"
}
setup "$T/github.com/o/r.git"; review PASS; integrate >/dev/null 2>&1
advance b; refused "kind=pr: PR を出した後に main が進んだ"
grep -qF 'git merge origin/main' "$T/err" && ok "kind=pr: main が進んだら git merge origin/main を案内する" || ng "kind=pr: main が進んだときの案内: $(cat "$T/err")"
git merge -q --no-edit origin/main; refused "kind=pr: 取り込んだ後のレビューが無い"
codex-review branch >/dev/null 2>&1; pushed "取り込んでレビューし直せば push し、PR は作り直さない"
advance a; merged c; codex-review branch >/dev/null 2>&1; pushed "衝突を解決した取り込みも push する"
setup "$T/github.com/o/r.git"; review PASS; integrate >/dev/null 2>&1; f0="$(git -C "$BARE" rev-parse feature/x)"
advance b; git fetch -q; git rebase -q origin/main; review PASS; refused "kind=pr: PR を出した後に rebase した"
[ "$(git -C "$BARE" rev-parse feature/x)" = "$f0" ] && ok "kind=pr: rebase したブランチを強制 push しない" || ng "kind=pr: rebase したブランチで feature/x が変わった"
# ---- kind=pr で PR を出した後にチームが PR のブランチを進めたら（直接のコミット・Update branch）、テストより先に止めて
#      git merge origin/feature/x を案内する（レビューが PASS でも）。取り込んでレビューし直せば、PR を作り直さずに push する
setup "$T/github.com/o/r.git"; review PASS; integrate >/dev/null 2>&1; add a 2
advance b 1 feature/x; f0="$(git -C "$BARE" rev-parse feature/x)"; review PASS; early "kind=pr: PR のブランチにチームがコミットした"
grep -qF 'git merge origin/feature/x' "$T/err" && [ "$(git -C "$BARE" rev-parse feature/x)" = "$f0" ] \
  && ok "kind=pr: PR のブランチが進んだら git merge origin/feature/x を案内し、feature/x を変えない" || ng "kind=pr: PR のブランチが進んだとき: $(cat "$T/err")"
git merge -q --no-edit origin/feature/x; codex-review branch >/dev/null 2>&1; pushed "PR のブランチを取り込んでレビューし直せば push し、PR は作り直さない"
# Update branch（PR のブランチへの main の取り込み）: main と PR のブランチの両方が進む。PR のブランチの取り込みを先に案内し、それで main も含む
setup "$T/github.com/o/r.git"; review PASS; integrate >/dev/null 2>&1; add a 2
advance b; (cd "$T/o" && git checkout -q feature/x && git merge -q --no-edit "$B" && git push -q origin HEAD:feature/x); review PASS
early "kind=pr: PR のブランチを Update branch で進めた"
grep -qF 'git merge origin/feature/x' "$T/err" && ok "kind=pr: main と PR のブランチが両方進んだら、PR のブランチの取り込みを案内する" || ng "kind=pr: Update branch のとき: $(cat "$T/err")"
git merge -q --no-edit origin/feature/x; codex-review branch >/dev/null 2>&1; pushed "Update branch を取り込めば main も含み、push する"
# PR のブランチの関門は kind=pr だけ: kind=bare は origin/feature/x が HEAD の祖先でなくても main へ push する
setup "$T/r.git"; git push -q origin HEAD:feature/x; advance b 1 feature/x; review PASS; accepted "kind=bare: origin/feature/x が進んでいても main へ push する"
# ポート付きの ssh の URL（ssh://git@ssh.github.com:443/o/r.git の形）でも、PR の対象は o/r
setup "$T/ssh.github.com:443/o/r.git"; review PASS; integrate >/dev/null 2>"$T/err"; rc=$?
[ "$rc" = 0 ] && grep -q -- '^pr create --repo github.com/o/r ' "$T/gh.log" && ok "GitHub: ポート付きの URL でも PR の対象は o/r" || ng "GitHub: ポート付きの URL: rc=$rc $(cat "$T/err") $(cat "$T/gh.log" 2>/dev/null)"
# integrate.bare が無ければ main へは push しない。GitHub のリポジトリは、展開した URL か書いたままの URL から
# 大文字小文字を問わず求める（実際の送り先は insteadOf で一時的な bare に向ける）
github_like() {
  name="$1" url="$2" to="$3" prefix="${4:-$2}"
  setup "$to" pr; git remote set-url origin "$url"; git config url."${5:-$BARE}".insteadOf "$prefix"; resetup --test ./scripts/check
  review PASS; m0="$(git -C "$BARE" rev-parse main)"
  integrate >/dev/null 2>"$T/err"; rc=$?
  [ "$rc" = 0 ] && [ "$(git -C "$BARE" rev-parse main)" = "$m0" ] && grep -q -- '^pr create --repo github.com/o/r ' "$T/gh.log" \
    && ok "GitHub: $name は PR を作るだけ" || ng "GitHub: $name: rc=$rc $(cat "$T/err") $(cat "$T/gh.log" 2>/dev/null)"
}
github_like "大文字の URL" https://GitHub.com/o/r.git "$T/r.git"
github_like "省略形（insteadOf で github.com の URL に展開）" gh:r.git "$T/github.com/o/r.git" gh: "$T/github.com/o/"
# kind=pr でも GitHub のリポジトリと分からないリモート（ssh の別名・core.sshCommand など）では、PR の対象が決まらないので止まる
setup "$T/r.git" pr; git remote set-url origin ghalias:o/r.git; git config url."$BARE".insteadOf ghalias:o/r.git; resetup --test ./scripts/check; review PASS
refused "kind=pr で GitHub のリポジトリと分からない"
[ ! -e "$T/gh.log" ] && ok "GitHub か分からなければ PR も作らない" || ng "GitHub か分からないのに gh を呼んだ: $(cat "$T/gh.log")"
# push 先が複数あると、どこへ送るか決められないので通さない（GitHub に混ざっていても main を直接変えない）
setup "$T/r.git"; G="$T/github.com/p.git"; rm -rf "$G"; git clone -q --bare "$BARE" "$G"
git remote set-url --add --push origin "$BARE"; git remote set-url --add --push origin "$G"; review PASS; g0="$(git -C "$G" rev-parse main)"
refused "push 先（pushurl）が複数ある"
[ "$(git -C "$G" rev-parse main)" = "$g0" ] && ok "push 先が複数でも GitHub の main を変えない" || ng "push 先が複数で GitHub の main が変わった"
# push 先が取得先と違う（pushurl）と、main の判定と PR の対象が push 先とずれるので通さない
setup "$T/r.git"; G="$T/github.com/p.git"; rm -rf "$G"; git clone -q --bare "$BARE" "$G"
git remote set-url --push origin "$G"; review PASS; g0="$(git -C "$G" rev-parse main)"
refused "push 先（pushurl）が取得先と違う"
[ "$(git -C "$G" rev-parse main)" = "$g0" ] && [ ! -e "$T/gh.log" ] && ok "push 先が取得先と違えば GitHub を変えない" || ng "pushurl が違うのに GitHub を変えた: $(cat "$T/gh.log" 2>/dev/null)"

[ "$fail" = 0 ] && echo "acceptance integrate: ok"
[ "$fail" = 0 ]
