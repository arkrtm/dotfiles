#!/bin/sh
# install.sh の検査: 空の HOME に対して実行し、(1) dotfiles.toml のリンクがすべて置かれること、(2) 既存ファイルが
# 退避されること、(3) Claude Code の skill は issue と wrap-up だけを置き（ほかの skill には触らない）、
# git の共通 hooks の設定と旧来のハーネスのものを置かず、~/.pi/agent/extensions は実ディレクトリのままにすること、(4) 再実行しても同じ結果になること、(5) ponytail の band を隠すファイル（中身 off）を無ければ置き、あれば書き換えないこと
#   sh tests/install.sh
set -eu
DOTFILES="$(cd "$(dirname "$0")/.." && pwd)"
T=""; trap 'trap "" HUP INT TERM; rm -rf ${T:+"$T"}' EXIT
trap 'exit 1' HUP INT TERM
# mise は、HOME を替える前に実体を決める（無ければ失敗。一時 HOME に取得させない）
DOTFILES_MISE="$(command -v mise)" || { echo "FAIL mise が無い（install.sh が使う。CI はワークフローで入れる）"; exit 1; }
export DOTFILES_MISE
T="$(trap '' HUP INT TERM; mktemp -d)"; export HOME="$T/home"; mkdir "$HOME"
# 安全装置: install.sh がリンクだけで止まる早期終了（DOTFILES_LINKS_ONLY）が無いと、一時 HOME に対してフル install が走る
# （mac では defaults write と launchd の登録も）
grep -qF 'DOTFILES_LINKS_ONLY' "$DOTFILES/install.sh" || { echo "FAIL install.sh に DOTFILES_LINKS_ONLY の早期終了が無い"; exit 1; }
fail=0
ok() { echo "ok   $1"; }
ng() { echo "FAIL $1"; fail=1; }

# 既存ファイル（ぶら下がりのリンクも）がある状態で実行 → 退避されてリンクに置き換わる。ほかの skill は残る
mkdir -p "$HOME/.config/tmux" "$HOME/.claude/skills/other"; echo old > "$HOME/.config/tmux/tmux.conf"
ln -s /nonexistent "$HOME/.zshrc"
echo other > "$HOME/.claude/skills/other/SKILL.md"
mkdir -p "$HOME/.pi/agent"; echo '{"mine": 1}' > "$HOME/.pi/agent/settings.json"
mkdir -p "$HOME/.codex"; echo 'model = "old"' > "$HOME/.codex/config.toml"
# この検査は worktree からも流すので、一時 HOME に限って worktree からの実行を許す
out1="$(DOTFILES_LINKS_ONLY=1 DOTFILES_ALLOW_WORKTREE=1 sh "$DOTFILES/install.sh" 2>&1)"
case "$out1" in *created*) ;; *) ng "初回の出力に created が無い（再実行の検査が意味を失う）" ;; esac
case "$out1" in *done.*) ng "install.sh がリンクだけで止まらなかった（DOTFILES_LINKS_ONLY）" ;; *) ok "install.sh はリンクだけで止まる（DOTFILES_LINKS_ONLY）" ;; esac

# dotfiles.toml のリンクがすべて置かれているか
links() { sh "$DOTFILES/tests/links.sh"; }
[ "$(links | wc -l)" -gt 10 ] && ok "dotfiles.toml のリンクを読み取れている" || ng "dotfiles.toml のリンクを読み取れない（以降の 2 件は無意味）"
links | while read -r src dst; do
  if [ -L "$HOME/$dst" ] && [ "$(readlink "$HOME/$dst")" = "$DOTFILES/$src" ]; then :; else echo "MISSING $dst"; fi
done | grep MISSING && ng "リンクされていない項目がある" || ok "dotfiles.toml のリンクがすべて置かれている"
[ "$(readlink "$HOME/.local/bin/dotf")" = "$DOTFILES/bin/dotf" ] && "$HOME/.local/bin/dotf" dot status --missing >/dev/null 2>&1 \
  && ok "リンクから呼んだ dotf が、宣言どおり（違いなし）と答える" || ng "dotf dot status --missing: $("$HOME/.local/bin/dotf" dot status --missing 2>&1 | tail -n 5)"
# リンクしないもの: lock は写し、~/.gitconfig は空、pi の設定は結合、~/.ssh は 700
[ ! -L "$HOME/.config/mise/mise.lock" ] && cmp -s "$HOME/.config/mise/mise.lock" "$DOTFILES/config/mise/mise.lock" && ok "mise.lock は写し" || ng "mise.lock が写しでない"
[ -f "$HOME/.gitconfig" ] && [ ! -s "$HOME/.gitconfig" ] && ok ".gitconfig は空で置く" || ng ".gitconfig"
grep -q '"packages"' "$HOME/.pi/agent/settings.json" && grep -q '"mine": 1' "$HOME/.pi/agent/settings.json" && [ ! -L "$HOME/.pi/agent/settings.json" ] \
  && ok "pi の settings.json は結合し、端末のキーを残す" || ng "pi の settings.json: $(cat "$HOME/.pi/agent/settings.json")"
case "$(ls -ld "$HOME/.ssh")" in drwx------*) ok ".ssh は 700" ;; *) ng ".ssh の権限: $(ls -ld "$HOME/.ssh")" ;; esac

[ "$(cat "$HOME/.config/tmux/"tmux.conf.bak.* 2>/dev/null)" = old ] && ok "既存ファイルは *.bak.<日時> に中身ごと退避される" || ng "既存ファイルが退避されていない"
[ "$(cat "$HOME/.codex/"config.toml.bak.* 2>/dev/null)" = 'model = "old"' ] && [ "$(cat "$HOME/.pi/agent/"settings.json.bak.* 2>/dev/null)" = '{"mine": 1}' ] \
  && ok "結合で書き換わる設定も、元の中身を退避する" || ng "結合する設定の退避: $(ls -A "$HOME/.codex" "$HOME/.pi/agent" | tr '\n' ' ')"
find "$HOME" -maxdepth 1 -type l -name '.zshrc.bak.*' | grep -q . && ok "既存のシンボリックリンク（ぶら下がりでも）も退避される" || ng "既存のリンクが退避されていない"

# 各リンク元が実在するか（宣言の書き間違いを検出）
links | while read -r src dst; do [ -e "$DOTFILES/$src" ] || echo "NOSRC $src"; done | grep NOSRC && ng "リンク元が存在しない項目がある" || ok "全リンク元が存在する"

# Claude Code の skill: issue・wrap-up・handoff を置き、ほかの skill はそのまま残す
[ "$(ls "$HOME/.claude/skills" | tr '\n' ' ')" = "grill handoff issue other reflect shape wrap-up " ] && [ "$(cat "$HOME/.claude/skills/other/SKILL.md")" = other ] \
  && ok "skill は grill・handoff・issue・reflect・shape・wrap-up を置き、ほかの skill には触らない" || ng "skill の置き方: $(ls "$HOME/.claude/skills" | tr '\n' ' ')"
grep -qx 'name: issue' "$HOME/.claude/skills/issue/SKILL.md" && grep -qx 'name: wrap-up' "$HOME/.claude/skills/wrap-up/SKILL.md" \
  && ok "skill の issue と wrap-up が読める" || ng "skill の issue・wrap-up の SKILL.md が無い"

# 旧来のハーネスのものを置かない。git の設定は共通 hooks の場所を指さない（各リポジトリの .git/hooks がそのまま効く）
for p in .local/bin/harness-hook .local/libexec/uv .config/git/hooks .claude/agents; do
  if [ -e "$HOME/$p" ] || [ -L "$HOME/$p" ]; then echo "STALE $p"; fi
done | grep STALE && ng "ハーネスのものが置かれている" || ok "ハーネスのもの（harness-hook・uv のリンク・git hooks・agents）を置かない"
[ -z "$(git config --file "$HOME/.config/git/config" --get core.hooksPath || true)" ] \
  && ok "git の設定は共通 hooks の場所を指さない" || ng "git の設定に共通 hooks の場所が残っている"

# スクショの転送（ss-sync）と、ssh の経路の判定（lan-reachable）はやめた。そのリンクを置かない
for p in .local/bin/ss-sync .config/ss-sync .local/bin/lan-reachable; do
  if [ -e "$HOME/$p" ] || [ -L "$HOME/$p" ]; then echo "STALE $p"; fi
done | grep STALE && ng "やめたもののリンクが置かれている" || ok "やめたもの（ss-sync・lan-reachable）のリンクを置かない"

# ponytail の band（プロンプトの上の行）は既定で隠す: 無ければ中身 off のファイルを置く。あれば書き換えない（下の再実行の後で確かめる）
B="$HOME/.claude/.ponytail-band"
[ "$(cat "$B" 2>/dev/null)" = off ] && ok "ponytail の band を隠すファイル（off）を置く" || ng "ponytail の band のファイル: $(cat "$B" 2>/dev/null || echo なし)"
echo on > "$B"; echo "[user]" > "$HOME/.gitconfig"

# pi: herdr が extensions に自分のファイルを書くので、ディレクトリごとリンクしない（リポジトリに書かれてしまう）
[ -d "$HOME/.pi/agent/extensions" ] && [ ! -L "$HOME/.pi/agent/extensions" ] && ok "pi の extensions はファイルごとのリンク" || ng "pi の extensions が実ディレクトリでない"
# pi の拡張と役は、dotfiles.toml に書き忘れると黙って効かない
miss="$(cd "$DOTFILES/config/pi" && for f in extensions/*.ts agents/*.md; do [ -L "$HOME/.pi/agent/$f" ] || echo "$f"; done)"
[ -z "$miss" ] && ok "pi の拡張と役はすべてリンクされる" || ng "リンクされていない pi のファイル: $miss"

# 再実行しても何も起きない（べき等）: 2 回目の出力に created / backup: が無い
out=$(DOTFILES_LINKS_ONLY=1 DOTFILES_ALLOW_WORKTREE=1 sh "$DOTFILES/install.sh" 2>&1)
case "$out" in *created*|*backup:*) ng "再実行でリンクや退避が発生した: $out" ;; *) ok "再実行しても何も起きない（べき等）" ;; esac
[ "$(ls "$HOME/.codex/"*.bak.* "$HOME/.pi/agent/"*.bak.* | wc -l | tr -d ' ')" = 2 ] && ok "変わらない設定は退避しない" || ng "再実行で退避が増えた"
cp "$HOME/.codex/config.toml" "$T/keep"
for x in '[mcp_servers.linear]\ncommand = "npx"\n' '[mcp_servers]\nlinear = { command = "npx" }\n' 'mcp_servers.linear.command = "npx"\n' '[mcp_servers."linear"]\ncommand = "npx"\n' '[mcp_servers.node]\ncommand = "n"\n[mcp_servers.linear]\nurl = "https://mcp.linear.app/mcp"\n'; do
  # shellcheck disable=SC2059 # \n を改行にする
  printf "$x" > "$HOME/.codex/config.toml"; cp "$HOME/.codex/config.toml" "$T/x"; rc=0
  DOTFILES_LINKS_ONLY=1 DOTFILES_ALLOW_WORKTREE=1 sh "$DOTFILES/install.sh" >/dev/null 2>&1 || rc=$?
  case "$x" in
    *npx*) [ "$rc" != 0 ] && cmp -s "$T/x" "$HOME/.codex/config.toml" && ok "command 方式の linear は、書かずに止まる" || ng "command 方式の linear: rc=$rc" ;;
    *) [ "$rc" = 0 ] && ok "ほかの表の command では止まらない" || ng "ほかの表の command: rc=$rc" ;;
  esac
done
cp "$T/keep" "$HOME/.codex/config.toml"
[ "$(cat "$B")" = on ] && ok "既にある band のファイル（on）は再実行でも書き換えない" || ng "既にある band のファイルが書き換わった: $(cat "$B")"

[ "$(cat "$HOME/.gitconfig")" = "[user]" ] && ok "既にある ~/.gitconfig は書き換えない" || ng ".gitconfig が書き換わった"

# サーバーの端末（--server）: 上の宣言に dotfiles.server.toml を重ねる。次からは引数なしでも重なり、ほかの端末には何も置かない
for p in .omlx .pi/agent/models.json .local/bin/pi-discord Library/LaunchAgents; do [ ! -e "$HOME/$p" ] || echo "$p"; done | grep . && ng "ふつうの端末にサーバーのものを置いた" || ok "ふつうの端末にサーバーのものを置かない"
V="$T/server"; mkdir -p "$V/.omlx"; echo '{"auth": {"api_key": "mine"}, "memory": {"soft_threshold": 0.8}}' > "$V/.omlx/settings.json"
server() { HOME="$V" DOTFILES_LINKS_ONLY=1 DOTFILES_ALLOW_WORKTREE=1 sh "$DOTFILES/install.sh" "$@" 2>&1; }
out="$(server --server)" && ok "--server で入る" || ng "--server: $out"
jq -e '.defaultProvider == "openai-codex" and (.enabledModels | any(startswith("omlx/")))' "$V/.pi/agent/settings.json" >/dev/null && ok "サーバーの pi は、予備に oMLX も使える" || ng "サーバーの pi の設定: $(cat "$V/.pi/agent/settings.json")"
jq -e '.auth.api_key == "mine" and .memory.soft_threshold == 0.8 and .server.host == "127.0.0.1"' "$V/.omlx/settings.json" >/dev/null && ok "oMLX の設定は結合し、端末のキーを残す" || ng "oMLX の設定: $(cat "$V/.omlx/settings.json")"
[ "$(readlink "$V/.pi/agent/models.json")" = "$DOTFILES/config/pi/server/models.json" ] && [ "$(readlink "$V/.pi/agent/extensions/pi-automode/config.json")" = "$DOTFILES/config/pi/automode.json" ] \
  && ok "サーバーのものを置き、auto mode などは共通のまま" || ng "サーバーのリンク: $(readlink "$V/.pi/agent/models.json")"
for n in omlx pi-discord; do
  python3 -c 'import plistlib, sys; d = plistlib.load(open(sys.argv[1], "rb")); assert d["Label"] == sys.argv[2] and d["WorkingDirectory"] == sys.argv[3]' "$V/Library/LaunchAgents/dotfiles.$n.plist" "dotfiles.$n" "$V" \
    && ok "launchd の設定: $n" || ng "launchd の設定: $n"
done
out="$(server)"; case "$out" in *created*|*backup:*) ng "サーバーの再実行で書き換えた: $out" ;; *) ok "引数なしの再実行でも、サーバーのまま何も起きない" ;; esac
out="$(server --sever)" && ng "知らない引数で止まらなかった" || ok "知らない引数では止まる"

# worktree（.git がファイル）からは実行しない: リンクが worktree を指し、worktree を消すと設定が読めなくなる
W="$T/w"; mkdir "$W"; cp "$DOTFILES/install.sh" "$W/"; echo 'gitdir: /nonexistent' > "$W/.git"
H="$T/h"; mkdir "$H"
if HOME="$H" DOTFILES_LINKS_ONLY=1 sh "$W/install.sh" >/dev/null 2>&1; then ng "worktree からの実行が止まらなかった"
elif [ -n "$(ls -A "$H")" ]; then ng "worktree からの実行で HOME に何か置かれた: $(ls -A "$H")"
else ok "worktree からの実行は止まり、何も置かない"; fi
mkdir "$W/bin"; cp "$DOTFILES/bin/dotf" "$W/bin/"
if HOME="$H" "$W/bin/dotf" dot apply --yes >/dev/null 2>&1; then ng "worktree の dotf が止まらなかった"; else ok "worktree の dotf も止まる"; fi

# mise の配布物の sha256 が合わなければ入れない（偽の curl。ネットワークは使わない）
mkdir "$T/fake"; printf '#!/bin/sh\nfor a; do o="$a"; done; echo bad > "$o"\n' > "$T/fake/curl"; chmod +x "$T/fake/curl"
if out="$(env -u DOTFILES_MISE HOME="$H" PATH="$T/fake:$PATH" DOTFILES_ALLOW_WORKTREE=1 sh "$DOTFILES/install.sh" 2>&1)"; then ng "sha256 の合わない mise で止まらなかった"
elif [ -n "$(ls -A "$H/.local/bin")" ]; then ng "sha256 の合わない mise を残した: $(ls -A "$H/.local/bin")"
else case "$out" in *"sha256 が合わない"*) ok "mise の sha256 が合わなければ、入れずに止まる" ;; *) ng "sha256: $out" ;; esac; fi

exit $fail
