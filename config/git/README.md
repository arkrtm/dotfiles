# config/git

端末だけの設定は `~/.gitconfig`（リポジトリの外。`git config --global` もここに書く）。

- 衝突の表示は diff3 のまま。zdiff3 にすると、git 2.35 より古い端末で merge も rebase も止まる
- `transfer.fsckObjects` で古いリポジトリの clone が止まったら `git -c transfer.fsckObjects=false clone …`

## 業務サーバー

git のアカウントと SSH 署名を変え、コミットから AI の署名を消す。`~/.gitconfig` に:

```ini
[user]
	name = <業務の名前>
	email = <業務のアドレス>
	signingKey = ~/.ssh/id_ed25519
[core]
	hooksPath = ~/.config/git/hooks-nosign
[gpg]
	format = ssh
[commit]
	gpgSign = true
```

- 公開鍵を GitHub などに Signing Key として登録する。`signingKey` は秘密鍵のパスにする（`.pub` だと、ssh-agent に鍵が無い端末でコミットできない）
- `core.hooksPath` は各リポジトリの `.git/hooks` より優先される。業務のリポジトリで git フックを使い始めたら見直す
- `config/git/hooks-nosign/` が消すのは、`Co-Authored-By`（`noreply@anthropic.com`・`noreply@openai.com` だけ）、`Claude-Session:`、`Generated with Claude Code`・`Generated with Codex` だけの行、`https://claude.ai/code/session_…` だけの行。人の共同作者と、文中で触れる行は残す
