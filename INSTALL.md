# 新しい端末

前提は `git` と `curl` だけ。Linux は `libatomic1` も要る（Node 26 以降。たいてい入っている。入れられなければ [config/mise/README.md](config/mise/README.md) の「Node」）。

`install.sh` の後に、要るものだけ一度ずつ:

| 何 | すること |
| -- | -- |
| GitHub | `gh auth login` |
| Claude Code | `claude` でログインし、プラグインを入れる（[config/claude](config/claude/README.md)） |
| pi とスマホ | `/login`・`/mcp` と Paseo（[config/pi](config/pi/README.md)） |
| サーバーにする mac | `install.sh --server` と Discord の Bot（[config/pi/server](config/pi/server/README.md)） |
| Codex | `codex login` と hook の承認（[config/codex](config/codex/README.md)） |
| 業務サーバー | `~/.gitconfig`（[config/git](config/git/README.md)） |
| ログインシェル（Linux） | 任意で `chsh -s "$(command -v zsh)"`。しなくても ssh とコンソールでは zsh になる |

GUI のある端末だけ（管理者の権限が要るので `install.sh` は入れない）:

| 何 | mac | Ubuntu | WSL（Windows 側に入れる） |
| -- | -- | -- | -- |
| 端末 | Ghostty（先に Homebrew を入れれば `install.sh` が入れる） | `snap install ghostty --classic`（26.04 以降は apt） | [WezTerm](config/wezterm/README.md) |
| フォント | Hack Nerd Font 3.5.0 以降 | 同じ。`~/.local/share/fonts` に置いて `fc-cache -f` | 同じ |
| クリップボード | — | `sudo apt install wl-clipboard` | `winget install -e --id equalsraf.win32yank` の後に `install.sh` |

`install.sh` の一部だけをやり直すには `dotf run <名前>`（`dotf tasks` で一覧）。端末だけの設定と秘密の置き場は [shell/README.md](shell/README.md)。
