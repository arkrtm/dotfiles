#!/bin/sh
# サーバーの端末（install.sh --server）: oMLX・モデル・常駐（dotf run server）。手順と理由は config/pi/server/README.md
set -eu
DOTFILES="$(cd "$(dirname "$0")/.." && pwd)"
unset MISE_OVERRIDE_CONFIG_FILENAMES
# モデル。版が勝手に変わらないように、コミットに固定する。別のモデルにするときは config/omlx と config/pi/server の名前も直す（tests/acceptance/server.sh が見る）
REPO=Jundot/Qwen3.6-35B-A3B-oQ3.5e-mtp
REV=6a2b1f5f0e0898f10c4eba08216691fa2f97a3b3
MODEL="$HOME/.omlx/models/${REPO#*/}"

PATH="$HOME/.local/bin:$HOME/.local/share/mise/shims:/opt/homebrew/bin:$PATH"
command -v brew >/dev/null 2>&1 || { echo "setup/server.sh: Homebrew が要る（https://brew.sh ）" >&2; exit 1; }
[ -d /Applications/oMLX.app ] || brew bundle --file="$DOTFILES/config/omlx/Brewfile"

# 取得は約 19 GB。途中で切れても、再実行で続きから。揃っていれば何もしない
if [ "$(cat "$MODEL/.dotfiles-rev" 2>/dev/null)" != "$REV" ]; then
  uvx --from 'huggingface_hub==1.33.0' hf download "$REPO" --revision "$REV" --local-dir "$MODEL"
  echo "$REV" > "$MODEL/.dotfiles-rev"
fi

# 常駐。動いているものは止めない（作業の途中かもしれない）
start() { # <名前>
  if launchctl print "gui/$(id -u)/dotfiles.$1" >/dev/null 2>&1; then
    echo "$1: 動いている（設定を変えたときは launchctl kickstart -k gui/$(id -u)/dotfiles.$1）"
  elif launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/dotfiles.$1.plist"; then echo "$1: 起動した"
  else echo "warning: $1 を起動できない（この mac の画面でログインしてから dotf run server）"; fi
}
mkdir -p "$HOME/Library/Logs"
start omlx
if [ -f "$HOME/.config/pi-discord/config.json" ]; then start pi-discord
else echo "pi-discord: ~/.config/pi-discord/config.json が無いので起動しない（config/pi/server/README.md）"; fi
