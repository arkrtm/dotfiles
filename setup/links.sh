#!/bin/sh
# dotfiles.toml に書けないリンクと権限（install.sh がリンクの後に呼ぶ。何度実行しても安全）
set -eu
DOTFILES="$(cd "$(dirname "$0")/.." && pwd)"

# ssh は設定ファイル（Include したファイルも）が他人に書けると拒むので、リンク先の権限を絞る
chmod 600 "$DOTFILES/ssh/config" "$DOTFILES/ssh/config.mux"

# zsh の補完の置き場。compaudit は fpath のディレクトリとその親が他人（group を含む）に書けると、対話の起動のたびに続けるか尋ね、
# 端末が無ければ compinit を打ち切る。umask 002 の端末では mkdir -p が 775 にするので、毎回 go-w にする
mkdir -p "$HOME/.local/share/zsh/site-functions"
chmod go-w "$HOME/.local/share/zsh" "$HOME/.local/share/zsh/site-functions"

# WSL: shell/zshenv が Windows の PATH を絞るので、名前で呼ばれる Windows の道具は ~/.local/bin にリンクする
# （powershell.exe は herdr・Codex のクリップボード、win32yank.exe は Neovim のクリップボード）。先が無ければリンクせず warning を出す
[ -n "${WSL_DISTRO_NAME:-}" ] || exit 0
link() { # <先> <名前>
  dst="$HOME/.local/bin/$2"
  [ "$(readlink "$dst" 2>/dev/null)" != "$1" ] || return 0
  if [ -e "$dst" ] || [ -L "$dst" ]; then bak="$dst.bak.$(date +%Y%m%d%H%M%S)"; mv "$dst" "$bak"; echo "backup: $dst -> $bak"; fi
  ln -s "$1" "$dst" && echo "link:   $dst -> $1"
}
ps=""; yank=""
if cmd="$(command -v cmd.exe)"; then
  sys32="$(dirname "$cmd")"
  ps="$sys32/WindowsPowerShell/v1.0/powershell.exe"
  # cmd.exe は Linux のディレクトリで起動すると UNC パスの警告を出すので、system32 で起動する。Windows のユーザー名は Linux と同じとは限らない
  if lad="$(cd "$sys32" && cmd.exe /c 'echo %LOCALAPPDATA%' 2>/dev/null | tr -d '\r')" && [ -n "$lad" ] && lad="$(wslpath -u "$lad" 2>/dev/null)"; then
    # winget は、Windows で開発者モードか管理者でないと Links にリンクを作れず、本体を Packages に置くだけになる
    for yank in "$lad/Microsoft/WinGet/Links/win32yank.exe" "$lad/Microsoft/WinGet/Packages/equalsraf.win32yank_"*/win32yank.exe; do
      if [ -e "$yank" ]; then break; fi
    done
  fi
fi
if [ -e "$ps" ]; then link "$ps" powershell.exe
else echo "warning: Windows の powershell.exe を見つけられず、リンクしない（続行）"; fi
if [ -e "$yank" ]; then link "$yank" win32yank.exe
else echo "warning: Windows の win32yank.exe を見つけられず、リンクしない（Neovim のクリップボードが動かない。Windows で winget install -e --id equalsraf.win32yank）"; fi
