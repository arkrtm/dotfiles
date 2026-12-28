# dotfiles

- このリポジトリは `$HOME` にリンクされている（`dotfiles.toml`）。元のチェックアウトでの編集は、保存した瞬間にこの端末の実環境に効く。`config/claude/settings.json` を壊すと Claude Code の設定が読めなくなるので、編集したらすぐテストする。worktree での編集は統合するまで効かない（`install.sh` は worktree からは実行しない）
- 置くものを足すのは `dotfiles.toml`（サーバーの端末だけなら `dotfiles.server.toml`）、道具は `config/mise/config.toml`（版の上げ方は `config/mise/README.md`）、宣言で書けない手順だけ `setup/`。Windows にも要るなら `windows/install.ps1` にも
- 開発の手順はプラグイン superpowers の skill に任せ、ここには置かない
- 指示・skill・`bin/integrate`・`bin/codex-review`・`bin/handoff` の流れ・担当・モデル・止まるときを変えたら、同じブランチで `config/agents/WORKFLOW.md` も合わせる
- 文書は短く保つ。設定や `--help` を見れば分かることは書かず、手順・理由・罠だけを書く。設定の理由は、その設定のコメントに
- 非 Windows ではコミットの前に `scripts/check`（`sh tests/static.sh`・`sh tests/install.sh`・`sh tests/acceptance.sh`）を通す。Windows では `scripts/check` が通らないため、代わりに `pwsh -NoProfile -File windows/tests/run.ps1` を実行し、Linux の検査は PR の CI で確かめる。`windows/` 外に未コミット差分がある場合、Windows の検査はその差分を含むクリーンな一時チェックアウトで実行する。変えたものによって追加する:

| 変えたもの | 追加の検査 |
| -- | -- |
| `install.sh`・`setup/`・`dotfiles.toml`・shell・mise | `sh tests/install-nosudo.sh`（docker が要る） |
| `config/nvim` | `sh tests/nvim.sh` |
| `config/pi` | `PACKAGES=1 sh tests/acceptance/pi.sh`（pi のある端末で） |
| プラグインの宣言・permissions・`config/claude/README.md` の手順 | `LIVE=1 sh tests/acceptance/claude-config.sh` |
| `windows/` | `pwsh -NoProfile -File windows/tests/run.ps1`（Windows だけ） |

CI は `scripts/check`・`install-nosudo.sh`・mac への導入と Neovim・pi の検査・Windows の検査を走らせる（`LIVE=1` だけは無い）。手元で通せない検査は、統合の前に CI で通す。mac のランナーは待ちが長く、新しい push が前の実行を取り消すので、コミットはまとめて push し、mac が終わるまで次を push しない。
