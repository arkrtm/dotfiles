# config/herdr

常時起動のサーバーで `herdr` を開き、その中でエージェントを動かす。PC からは herdr に入り直し、スマホからは Claude アプリ（Claude Code）か Paseo（[pi](../pi/README.md)）で見る。

- `config.toml` の kitty の行より前は `windows/herdr/config.toml` と同じにする（検査が見る）
- 前に公式のインストーラーで入れた端末は、`~/.local/bin/herdr` が残ると版が二重になる。`mise which herdr` で入っていることを確かめて消す

## 自動の引き継ぎ（Claude Code）

文脈が 60% を超えたときと、統合の後に次の issue へ移るときに、Claude は記憶に保存して `handoff` を呼ぶ。`handoff` はターンの終わりを待って `/clear` を送り、clear を確かめてから続きの指示を送る。

- herdr か tmux の中なら人の操作は要らない。外では続きを tinymemory に預けるので、`/clear` して「続けて」と言う
- 続きの指示には合言葉（`[handoff <id>]`）が付く。別の会話に届いたら Claude は従わない
- 待つ間に人が `/clear`・`/resume` したら取り消す。確かめてから送るまでの一瞬だけは防げず、再開した会話に `/clear` が届くことがある（`/resume` で戻せる）
- 止まった理由は `~/.local/state/handoff.log`

## サブエージェントの表示

herdr の中では、サブエージェントの進みを右の列の pane に出す（同時に 3 つまで）。名前は `<役割> · <モデル> <effort>`。workflow のエージェントは数が多いので出さない。agent teams の分割表示は herdr では出ない。
