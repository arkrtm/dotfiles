#!/bin/sh
# Neovim のプラグインを lazy-lock.json の版に揃える（dotf run nvim。端末間の差分を防ぐ）
# mise exec で tree-sitter も PATH に載せ、init.lua の treesitter の有効・無効が呼んだシェルの PATH で変わらないようにする
set -eu
cd "$HOME"
unset MISE_OVERRIDE_CONFIG_FILENAMES
MISE="$HOME/.local/bin/mise"
"$MISE" which nvim >/dev/null 2>&1 || exit 0
"$MISE" exec -- nvim --headless "+Lazy! restore" +qa >/dev/null 2>&1 || echo "warning: nvim プラグインの restore に失敗"
