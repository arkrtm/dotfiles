# config/mise

## 版の固定と更新

全端末に同じ版を入れるため、`mise.lock` で版・URL・checksum を固定する。上げるときは、リポジトリのルートで固定を作り直す → `sh scripts/check` と `sh tests/install-nosudo.sh` → コミット。ほかの端末は `git pull` の後に `install.sh`。

```sh
MISE_CONFIG_DIR="$PWD/config/mise" mise lock --global --bump --platform linux-x64,linux-arm64,macos-arm64,windows-x64
```

- 道具を足す・消すだけなら `--bump` を外す。`config.toml` に版を書いた道具は、先にそこを直す（tinymemory はリリースのたびに）
- `MISE_CONFIG_DIR` を忘れると、端末の写しの lock が変わるだけ。`mise upgrade`・`mise use -g` も同じで、次の `install.sh` で戻る
- 公開 24 時間未満の版は `latest` で選ばれない（サプライチェーン対策）
- PowerShell では先に `$env:MISE_CONFIG_DIR = "$PWD\config\mise"`、後で `Remove-Item env:MISE_CONFIG_DIR`

| 何 | 版の場所 |
| -- | -- |
| mise 本体 | `install.sh`（版と sha256）と `windows/install.ps1`。同じ版にそろえ、先に `mise self-update --yes <版>` してから上の lock |
| git（古い git の Linux だけ） | `MISE_CONFIG_DIR="$PWD/config/git/mise" mise lock --global --bump --platform linux-x64,linux-arm64`（入れるのは `setup/git.sh`） |
| Neovim のプラグイン | nvim で `:Lazy update` → `sh tests/nvim.sh` |
| zsh のプラグイン | `dotfiles.toml` の `ref` |
| pi の package | `config/pi/settings.json` |

## 罠

- `config.toml` の後半はテーブル形式。その後ろに `key = value` を書くとテーブルに入る
- lock は `~/.config/mise/` に**写す**。mise が版を入れるたびに書き足すので、リンクだとリポジトリが変わる
- mac の eza だけは Homebrew（配布物が無く lock に書けない）。Intel の mac と musl の Linux は対象外

## Node

- 版はプロジェクトの `mise.toml`・`.node-version`・`.nvmrc`、無ければ lock の LTS。新しい LTS（毎年 10 月）は、先に mise 本体を上げてから lock を作り直す
- `npm i -g` の道具は、その版の Node に入る（版を変えると無くなる）。pnpm・yarn は、corepack を同梱しない Node 25 以降では別に入れる
- `libatomic1` を入れられない Linux では、`~/.config/mise/config.local.toml` に `[tools]` と `node = "24"` を書き、一度 `mise lock --global --local`
