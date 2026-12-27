# dotfiles

AI エージェントと働くための開発環境。mac・Linux・WSL 共通で、sudo は要らない。

```sh
git clone https://github.com/arkrtm/dotfiles.git ~/dotfiles
~/dotfiles/install.sh
```

自分のサービスを動かす mac では `install.sh --server`（pi をローカルの LLM と Discord で使う。[config/pi/server](config/pi/server/README.md)）。

更新は `git pull` の後にもう一度 `install.sh`（何度実行しても安全。既存のファイルは `*.bak.<日時>` に退避する）。Windows は [windows/README.md](windows/README.md)。

- 何を置くか: [dotfiles.toml](dotfiles.toml)（違いを見るのは `dotf dot status`）、道具: [config/mise/config.toml](config/mise/config.toml)
- 開発の流れ: [config/agents/WORKFLOW.md](config/agents/WORKFLOW.md)
- 新しい端末でのログインなど: [INSTALL.md](INSTALL.md)
- 道具ごとの罠と手順: [config](config/README.md)・[shell](shell/README.md)・[ssh](ssh/README.md)・[bin](bin/README.md)・[tests](tests/README.md)
