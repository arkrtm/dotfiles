---
name: issue
description: Linear の issue を起点に作業を始めるとき（ユーザーが ARK-nn を示したとき、「ARK-nn をやって」と言ったとき）に使う
allowed-tools: Bash(gh pr view:*), Bash(gh pr checks:*)
argument-hint: "<ARK-nn> [補足]"
---

Linear の issue（引数の先頭の ARK-nn）を起点に作業する。

1. 読む: `get_issue`（関連・親子も含む）とコメント。既存の決定事項があれば従う
2. 着手を記録: 状態を In Progress、担当を me にする
3. 要件を固める: 不明点・複数に解釈できる点・前提をすべて洗い出し、選択肢での質問（グローバル指示の読み替えを参照）でまとめて質問する。**完全に理解するまで設計・実装に入らない**。要件があいまいなら shape skill の観点で聞く
   - 設計の判断がある作業では、こちらの案を見せる前に、ユーザーの案を 3 行で聞く: データの形、境界（どこで分けるか）、一番怖い失敗。計画ができたら、違った点と理由を 1〜3 行で返す（考える力を残すため）。「飛ばす」と言われたら聞かない。小さな修正では聞かない
4. issue の**本文**に書く（`save_issue` の patch で追記。コメントではない）:
   - `## 要件（合意）`: ユーザーの言葉をなるべくそのまま
   - `## 受け入れ条件`: 成果物を**実際に動かして確かめられる性質**で、1 行ずつ `AC1:` `AC2:` … の番号を付けて書く（「入力・操作 → 期待する結果」と確かめ方）
     - データ: 件数、列と型、必須の値の欠け、値の範囲・形式、一意性、参照の整合、集計値、再現性（乱数の種）、境界（空・最大・重複や欠損のある入力）
     - CLI・スクリプト: 出力、終了コード、作るファイル、異常な入力、2 回実行したとき
     - API・ライブラリ: 応答の形と値、エラー。画面: 操作の手順と、表示・状態
     - 本物の入力の場所（無理なら本番に近いサンプルを用意すること）と、成果物の動かし方
     - 「正しく動く」「要件を満たす」のような確かめられない書き方はしない
5. 4 の内容を示して**ユーザーの合意を得てから**進める
6. ブランチと worktree: 名前と作り方はグローバル指示の Git の節に従う（元のチェックアウトの下の `.worktrees/<作業内容>` に、fetch した `origin/<最上位>`（`integrate setup --show` の base。設定が無ければ先に setup）から `--no-track` で `feature/<作業内容>` を作る）。作ったら中に移り、本文の先頭の説明の後に `ブランチ: feature/<作業内容>` を追記する。本文にブランチ名がすでにあれば作らない: `git worktree list` に登録済みの worktree があればそこへ移り、無ければ `git -C <元> worktree add <元>/.worktrees/<作業内容> feature/<作業内容>`
   - PR がある issue の再開（`gh pr view feature/<作業内容> --json state,mergeable,number` の `state` が `OPEN`。`<番号>` はその `number`）: 指摘と CI を読む前に今の時刻を控え、`gh pr view feature/<作業内容> --comments` で人のレビューの指摘を、`gh api --paginate 'repos/{owner}/{repo}/pulls/<番号>/comments'` で行に付いた指摘を、`gh pr checks feature/<作業内容>` で CI の結果を読む（`{owner}`・`{repo}` は gh が埋める）。`mergeable` が `CONFLICTING` なら `git merge origin/<最上位>` で取り込む（グローバル指示の Git の節）。直すものは 7 の手順で直してコミットを足し（rebase しない）、直したときは 9 へ進み、integrate の後に、Linear に「PR を確認した（<控えた時刻>）」とコメントする。直すものが無ければ（返事だけでよい指摘、直せない CI の失敗など）、すぐに同じコメントをし、In Review のまま次の作業へ進む（wrap-up の 5 の 5）
7. 設計・計画・実装は開発手順の skill（superpowers。どれを使い、どれを置き換えるかはグローバル指示の表）で、worktree の中で進める。計画の全文は元のチェックアウトの `.superpowers/plans/<ARK-nn>-<名前>.md` に置き、本文にそのパスを書く（worktree の中に置かない）。コミットの前に、そのリポジトリの指示ファイル（CLAUDE.md / AGENTS.md）に書いたテストを今の内容で通す
8. コメントの節目はグローバル指示の Linear の節に従う。要件が変わったら本文を直す
9. 完了時: 統合の前に wrap-up skill（結果のコメントも兼ねる）、グローバル指示の Git の節の方法で統合、統合の後にもう一度 wrap-up skill（Done・relay・worktree の片づけ。kind が `pr` で PR がマージ待ちなら In Review にして残し、次の作業へ進む）

引数: $ARGUMENTS（先頭が issue。残りは補足。展開されないツールでは、ユーザーの依頼文から読み取る）
