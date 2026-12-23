#!/bin/sh
# dotfiles.toml の [dotfiles] のうち、ふつうのリンクを「<リポジトリ内のパス> <$HOME からの配置先>」の行で出す（ほかの検査が使う）
sed -n 's|^"~/\([^"]*\)" = "\([^"]*\)"$|\2 \1|p' "$(dirname "$0")/../dotfiles.toml"
