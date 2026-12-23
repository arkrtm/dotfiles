#!/bin/sh
# zsh（無い端末だけ）と、道具の補完（dotf run zsh）
set -eu
cd "$HOME" # mise を、呼んだ場所の設定に左右されずに実行する
unset MISE_OVERRIDE_CONFIG_FILENAMES
MISE="$HOME/.local/bin/mise"

# zsh が無ければ静的ビルド（zsh-bin）を ~/.local に入れる（/etc/shells は触らない。chsh できない時は bash_profile が exec zsh）
if ! command -v zsh >/dev/null 2>&1 && [ ! -x "$HOME/.local/bin/zsh" ]; then
  # インストーラーはコミットを固定して取得する（中の sha256 で配布物を検証するので、スクリプト自体の改ざんを防ぐ）。取得失敗は set -e で止める
  zsh_bin_install="$(curl -fsSL https://raw.githubusercontent.com/romkatv/zsh-bin/0c5d2f31679a6bd9a639c1d0b027feed7c271625/install)"
  sh -c "$zsh_bin_install" -- -q -d "$HOME/.local" -e no -a sha256
fi

# 補完を道具に書き出させる（git・tmux・jq は zsh に同梱の補完がある）。再実行で道具の版に追随する。足すときは zcomp を 1 行足す。
# 一時ファイルに書いてから置き換え、道具が無い・失敗・出力が空なら前のファイルを残して warning を出す（続行）。stderr は捨てる（mise の更新の知らせなどを混ぜない）
ZCOMP="$HOME/.local/share/zsh/site-functions"
zcomp() { # <名前> <コマンド…>
  zc_name="$1"; shift
  if "$MISE" exec -- "$@" > "$ZCOMP/_$zc_name.new" 2>/dev/null && [ -s "$ZCOMP/_$zc_name.new" ]; then
    mv "$ZCOMP/_$zc_name.new" "$ZCOMP/_$zc_name"
  else
    rm -f "$ZCOMP/_$zc_name.new"
    echo "warning: zsh の補完 $zc_name を作れなかった（続行）"
  fi
}
zcomp gh gh completion -s zsh
zcomp mise "$MISE" completion zsh
zcomp uv uv generate-shell-completion zsh
zcomp uvx uvx --generate-shell-completion zsh
zcomp rg rg --generate complete-zsh
zcomp fd fd --gen-completions zsh
