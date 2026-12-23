#!/bin/sh
# エージェントの本体・プラグイン・hook（dotf run agents）。設定ファイルは dotfiles.toml
set -eu
cd "$HOME"
unset MISE_OVERRIDE_CONFIG_FILENAMES

# tinymemory の hook は PATH + ~/.local/bin + ~/.cargo/bin しか探さない（hook 文字列は Codex の
# 信頼ハッシュに固定されていて変更不可）。PATH が最小でも見つかるよう ~/.local/bin に shim を置く
ln -sfn "$HOME/.local/share/mise/shims/tinymemory" "$HOME/.local/bin/tinymemory"

# Codex 本体は公式のインストーラー（~/.local/bin、sha256 で検証）。入っていれば何もしない（npm などで入れた端末もそのまま）。
# ~/.local/bin が PATH に無いと起動ファイル（dotfiles へのリンク）に書き足すので、PATH に入れてから呼ぶ
CODEX="$(command -v codex || echo "$HOME/.local/bin/codex")"
# 取得や導入に失敗しても（オフラインなど）止めず、Codex の後続だけ飛ばす
if [ ! -x "$CODEX" ]; then
  if codex_install="$(curl -fsSL https://chatgpt.com/codex/install.sh)"; then
    PATH="$HOME/.local/bin:$PATH" CODEX_NON_INTERACTIVE=1 sh -c "$codex_install" || true
  fi
  [ -x "$CODEX" ] || echo "warning: Codex を入れられなかった（続行。install.sh の再実行で入れ直す）"
fi
# ponytail は宣言だけでは入らない（ログインは要らない）。superpowers は Codex 公式のカタログにあり、ログインの後に config/codex/README.md の手順で入れる
if [ -x "$CODEX" ]; then
  "$CODEX" plugin marketplace add DietrichGebert/ponytail >/dev/null && "$CODEX" plugin add ponytail@ponytail >/dev/null \
    || echo "warning: Codex に ponytail を入れられなかった（続行）"
fi
# tinymemory の Codex の hook（~/.codex/hooks.json）と skill。承認は Codex の /hooks で端末ごとに一度
"$HOME/.local/bin/tinymemory" init codex >/dev/null
