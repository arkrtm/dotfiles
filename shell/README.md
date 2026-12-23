# shell

端末だけの設定と秘密（トークンなど）は、リポジトリの外に書く:

| ファイル | 読むもの |
| -- | -- |
| `~/.zshenv.local` | すべての zsh と bash。スクリプトとエージェントのコマンドにも渡る。POSIX sh で書く |
| `~/.zshrc.local` | 対話の zsh |
| `~/.bashrc.local` | 対話の bash |

- `z <名前の一部>` でよく行く場所へ移動、`zi` で選ぶ。`Ctrl-R` 履歴、`Ctrl-T` ファイル、`Alt-C` ディレクトリ
- bash のログインは自動で zsh に変わる。zsh が壊れて入れないときは `ssh -t <host> 'NO_ZSH=1 bash -l'`
- WSL では Windows の PATH を system32 と WINDOWS だけに絞る。ほかの Windows の道具は絶対パスで呼ぶか `~/.zshenv.local` で足す
