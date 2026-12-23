# config

各設定の理由は、そのファイルのコメントに書く。README があるのは、手順か、見ても分からない罠があるものだけ。

- [agents](agents/README.md): 全エージェント共通の指示と skill、[開発の流れ](agents/WORKFLOW.md)
- [claude](claude/README.md)・[pi](pi/README.md)・[codex](codex/README.md): 各エージェントの導入と罠
- [herdr](herdr/README.md): エージェントを並べて動かすサーバー
- [git](git/README.md): 業務サーバーでの違い
- [mise](mise/README.md): 道具の版の上げ方
- [wezterm](wezterm/README.md): WSL の端末

## Neovim

エージェントが書いた変更を読んで、指摘を返すための設定。ファイルが外で変わると、開いているバッファにすぐ映る。`<leader>`（Space）を押して待つとキーの一覧が出る。

| キー | すること |
| -- | -- |
| `<leader>gd` / `gb` / `gh` | 未コミットの変更 / ブランチ全体 / このファイルの履歴を見る |
| `<leader>an` → `<leader>as` | 行（選択範囲）に指摘を書きためて、まとめてエージェントに送る |
| `<leader>aa` / `ay` | 今の場所を付けて聞く / 場所をコピーする |
| `<leader>f…` | ファイル・文字列・シンボルを探す |

送り先は、同じ herdr か tmux の中にいて、同じリポジトリで動いているエージェント。

## tmux と herdr

キーは同じ（prefix は `C-g`）。違うのは設定の再読込だけで、tmux は `r`、herdr は `R`（herdr の `r` はサイズ変更）。普段は herdr、herdr が無い場所や使えない場所では tmux。自動の handoff と Neovim からの送信はどちらでも動く。
