#!/bin/sh
# dotfiles セットアップ（mac / linux 共通、sudo 不要、何度実行しても安全）
# 置くものの宣言は dotfiles.toml、道具は config/mise/config.toml、手順は setup/。ここは mise を入れて、それらを順に適用するだけ
set -eu
DOTFILES="$(cd "$(dirname "$0")" && pwd)"
dotf() { "$DOTFILES/bin/dotf" "$@"; }
# worktree からの実行は bin/dotf も止めるが、mise を入れる前に止める
if [ -f "$DOTFILES/.git" ] && [ -z "${DOTFILES_ALLOW_WORKTREE:-}" ]; then
  echo "install.sh: worktree からは実行しない（元のチェックアウトで実行する）" >&2
  exit 1
fi
# 呼んだシェルの mise の設定に左右されない
unset MISE_ENV MISE_CONFIG_DIR MISE_GLOBAL_CONFIG_FILE

# 1. mise 本体（~/.local/bin/mise）。版と sha256 を固定する。版の上げ方は config/mise/README.md の「版の固定と更新」。windows/install.ps1 の $MiseVersion と同じ版
MISE_VERSION=v2026.11.3
MISE_SHA256="
linux-x64    c2f7e814cb39f60b7f67a0ff36cb805e94128bf2dff09d175309d0f095b8cc3b
linux-arm64  a9a2a66bbbe87ea9cc849e1f006606ae2b34f3d3ba56a54d5cd5d64b6557d164
macos-arm64  6d39119ab914c54ab865204dee9337c71b83a7ed1e730f663c2fc3453e38fe9c
"
install_mise() {
  case "$(uname -s)-$(uname -m)" in
    Linux-x86_64) p=linux-x64 ;; Linux-aarch64 | Linux-arm64) p=linux-arm64 ;; Darwin-arm64) p=macos-arm64 ;;
    *) echo "install.sh: 対象外の端末: $(uname -s)-$(uname -m)（config/mise/README.md の「版の固定と更新」）" >&2; return 1 ;;
  esac
  sum="$(echo "$MISE_SHA256" | awk -v p="$p" '$1 == p { print $2 }')"
  mkdir -p "$HOME/.local/bin"
  # 一時ファイルに取得し、sha256 が合ってから置き換える
  new="$HOME/.local/bin/.mise.new"
  curl -fsSL "https://github.com/jdx/mise/releases/download/$MISE_VERSION/mise-$MISE_VERSION-$p" -o "$new" || { rm -f "$new"; return 1; }
  got="$( (sha256sum "$new" 2>/dev/null || shasum -a 256 "$new") | cut -d ' ' -f 1)"
  [ "$got" = "$sum" ] || { rm -f "$new"; echo "install.sh: mise の sha256 が合わない（$got）" >&2; return 1; }
  chmod 755 "$new" && mv "$new" "$HOME/.local/bin/mise"
}
# DOTFILES_MISE を渡すと（検査の一時ホーム）、その mise を使って入れない
if [ -z "${DOTFILES_MISE:-}" ]; then
  [ "$("$HOME/.local/bin/mise" --version 2>/dev/null | cut -d ' ' -f 1)" = "${MISE_VERSION#v}" ] || install_mise
fi

# 2. 置くもの（dotfiles.toml の [dotfiles]）。リンクの場所に別のものがあれば *.bak.<日時> に退避する（mise は実ファイルがあると何も置かずに止まり、
# 別の場所へのリンクは黙って付け替えるため）
status="$(dotf dot status --json)"
printf '%s\n' "$status" | awk -F '"' '$2 == "target" { t = $4 } $2 == "mode" { m = $4 } $2 == "state" && m == "symlink" && $4 != "applied" { print t }' |
  while IFS= read -r t; do
    dst="$HOME/${t#"~/"}"
    if [ -e "$dst" ] || [ -L "$dst" ]; then
      bak="$dst.bak.$(date +%Y%m%d%H%M%S)"
      mv "$dst" "$bak"
      echo "backup: $dst -> $bak"
    fi
  done
# 結合する設定は、書き換わったときだけ元の中身を残す
codex="$HOME/.codex/config.toml"
if [ -f "$codex" ] && dotf config get -f "$codex" mcp_servers.linear.command >/dev/null 2>&1; then
  echo "install.sh: $codex の [mcp_servers.linear] が command 方式なので止まる（url 方式と混ざると Codex が起動しない。この表を消してから再実行する）" >&2
  exit 1
fi
for f in "$codex" "$HOME/.pi/agent/settings.json"; do [ ! -f "$f" ] || cp -p "$f" "$f.before"; done
rc=0; dotf dot apply --yes || rc=$?
for f in "$codex" "$HOME/.pi/agent/settings.json"; do
  [ -f "$f.before" ] || continue
  if cmp -s "$f" "$f.before"; then rm -f "$f.before"; continue; fi
  bak="$f.bak.$(date +%Y%m%d%H%M%S)"; [ ! -e "$bak" ] || bak="$bak.$$"
  mv "$f.before" "$bak"; echo "backup: $f -> $bak"
done
[ "$rc" = 0 ] || exit "$rc"
sh "$DOTFILES/setup/links.sh"
# リンクと設定だけを置きたい時（検査。pull の後の反映も）はここで終わる
[ -z "${DOTFILES_LINKS_ONLY:-}" ] || exit 0

# 3. zsh のプラグイン。取得の失敗は致命にしない（オフラインでも続ける。zshrc はファイルがあるときだけ読み、再実行で入る）
# 前の install.sh が作った clone には origin が無く、mise が更新を拒むので足す
for n in zsh-autosuggestions zsh-syntax-highlighting; do
  d="$HOME/.local/share/zsh/plugins/$n"
  [ ! -d "$d/.git" ] || git -C "$d" remote get-url origin >/dev/null 2>&1 || git -C "$d" remote add origin "https://github.com/zsh-users/$n.git"
done
dotf bootstrap repos apply --yes || echo "warning: zsh のプラグインを取得できなかった（続行）"
# 4. 道具。lock の版だけを入れる（lock に無い道具・checksum の合わない配布物は入れず止まる）
dotf install --yes --locked
# 5. 残りの手順（dotfiles.toml の [tasks]）
dotf run bootstrap

# integrate と codex-review が使う機能で確かめる。システムの git なので、ここでは入れない
git patch-id --verbatim </dev/null >/dev/null 2>&1 || echo "warning: $(git --version) は古く、integrate で統合できない（2.39 以上にする。INSTALL.md）" >&2
echo "done."
