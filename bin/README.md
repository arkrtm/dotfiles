# bin

使い方と理由は、各ファイルの先頭のコメントに書く。

人が使う:

- `dotf`: この dotfiles の適用と確認（`dotf dot status`・`dotf tasks`・`dotf run <名前>`）
- `integrate setup`: リポジトリごとに一度の設定（下）
- `integrate --human-approved`: テストや検査を弱める変更を、確かめたうえで通す
- `geoview FILE`: GeoTIFF の情報とプレビュー（yazi も使う）

エージェントが使う: `codex-review`（レビュー）、`integrate`（統合はこれだけ）、`handoff`（引き継ぎ）、`notify`（止まった理由を `~/.local/state/agent-notify.log` に残す）。

Paseo が使う: `pi-paseo`（端末で開いている pi を、アプリからも操作する）。

launchd が使う（サーバーの端末だけ）: `pi-discord`（Discord から pi を使う）。

Claude Code のフック: `agent-status`・`agent-pane`・`context-nudge`・`japanese-check`（pi も使う）・`claude-env`・`integrate-hook`。

## integrate setup

origin のあるリポジトリでは、設定が済むまでエージェントの編集を止める（Bash での書き換えは捕らえない）。引数なしで実行すると、推測を既定値に 1 つずつ尋ねる。

| kind | 使う場面 | 統合 |
| -- | -- | -- |
| `bare` | 自分のサーバーの bare | base へ直接 push |
| `github` | 自分の GitHub | base へ直接 push |
| `pr` | チームの GitHub | base に向けた PR を作るまで |

- 設定はリポジトリの外の `~/.config/integrate/repos/` に、origin の URL ごとに置く。`integrate setup --show` で見る
- 上書きは人が端末で `integrate setup --force`
- この dotfiles は `integrate setup --kind github --base main --test 'sh scripts/check'`
