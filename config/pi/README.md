# config/pi

[pi](https://pi.dev) は主に使うコーディングエージェント。Claude Code と同じ指示・skill・記憶で動く。

- `settings.json` はリンクせず結合する（pi も書き込むため）。ここにあるキーは `install.sh` のたびにここの値に戻る。package の版もここで固定する
- `extensions/` の拡張は 1 つずつ `dotfiles.toml` でリンクする（herdr が同じ場所に自分のファイルを書くため）
- 変えたら `PACKAGES=1 sh tests/acceptance/pi.sh`（本物の package も入れて、偽のモデルで動かす。課金なし）
- サーバーの端末だけは、Discord から使い、予備にローカルの LLM を置く（[server](server/README.md)）

| したいこと | 使うもの |
| -- | -- |
| 実行の前の安全の確認 | `pi-automode`（Claude Code の auto mode に当たる。規則 → `gpt-6-luna` の判定 → 答えを読めなければ止める）と `guard.ts`（push・秘密のファイル・**許可していない提供元のモデル**を必ず止める） |
| 文脈を軽く保つ | `context.ts`: 区切りでモデルが自分の要約に置き換えて続ける（`compact`）。使わなくても、埋まれば pi が要約する。要約は tinymemory にも残る。内訳は `/context` |
| サブエージェント | `pi-subagents` と `agents/` の 4 つの役 |
| web の検索と取得 | `pi-web-access`。検索は OpenAI だけ、取得はこの端末から直接（`web-search.json`） |
| 質問・TODO | `ask_user_question`（スマホでも選べる）・`todo`（`/todos`） |
| 変更を読んで直させる | `/diff`（`Alt+S`。`pi-slopchop`）: 差分の行に `f` で「直す」、`d` で「説明して」を付け、`s` で入力欄に入れる。送る前に直せる |
| 画面を短く保つ | `pi-tidy`: ツールの実行と思考を畳む。思考は 1 行、`bash` は最後の 3 行だけが、動いている間その場で流れる。終わった作業は全体が 1 行になる。クリックか `Ctrl+O` で開く |
| 見た目 | `themes/onedark.json`（端末・Neovim と同じ配色）と `footer.ts`（入力欄の頭の `❯`、モデル・ブランチ・未コミットの行数と、文脈・ChatGPT の 5 時間と週の枠を使った割合。安全の確認は、操作を止めたときか切れているときだけ出る） |
| 完了と入力待ちの通知 | `status.ts`（tmux のウィンドウ名と、デスクトップ通知。Windows Terminal ではベル） |
| 脇道の質問 | `/btw 質問`（会話に残さない） |
| Python | `python.ts`: 変数の残る Python と、`.py` を直した直後の `ruff` |
| スマホからの操作 | `paseo.ts`: 端末で開いている pi を Paseo のアプリからも操作する（下） |
| 日本語 | `japanese.ts`: 日本語でない応答を書き直させる |
| 開発の流れ・簡潔さ・記憶 | superpowers・ponytail・`pi-tinymemory` |

- auto mode に止められた操作を通すには、普通の発言で「〜してよい」と伝える（質問の選択肢への答えは許可に数えない）。判定なしで通すコマンドと、必ず聞くコマンドは `automode.json`
- `automode.json` の `allow` は、中身を読まない確認のコマンドと、決まったレビューの起動だけを足す（判定は 1 回に数秒かかる）。`cd <場所> && git log` は、組み合わせごと書く。`cd` だけを通すと、`guard.ts` は `cd` の行き先を追わないので、続く `rg` などが別の場所の秘密のファイルを判定なしで読める
- 思考の深さは、メインが medium、計画・実装・検証の役が high（2026-12 に gpt-6.2-sol で、小さな Python の課題 2 つを 2 回ずつ解かせた結果: どちらも全問正解で、medium は平均 146 秒、high は 234 秒）
- 共通の指示で別の方法に置き換えた superpowers の skill と、使わない package の skill は読み込まない（`settings.json` の `packages`）
- GPT は入力が 272k トークンを超えると単価が上がるので、窓が 500k のモデルは 240k で要約する（`settings.json` の `compaction`）
- 検索の package には中国の提供元も入っている。`allowedProviders` を広げない

## 入れなかったもの

| package | 理由 |
| -- | -- |
| `pi-rewind`（巻き戻し） | 起動のたびに、同じリポジトリのほかのセッションの巻き戻し地点を消す。並行して使えない |
| `pi-powerline-footer`・`pi-zentui` など | 1〜4 万行。欲しい 2 行は `footer.ts` で足りる |
| `pi-lens`・`pi-lsp`（LSP の診断） | プロジェクトの lint・型検査とテストで足りる。Python は `python.ts` が `ruff` にかける |
| `pi-background-tasks` | 7 万行。長く動かすものは tmux か herdr の別の pane で動かす |

## 新しい端末

`install.sh` の後に一度:

```sh
pi          # 初回に package を取得する。/login で ChatGPT（openai-codex）にログインし、/mcp で linear を認可する
herdr integration install pi   # herdr を使う端末だけ
```

- pi から Anthropic のモデルは使わない（guard が止める）。API は従量課金で、サブスクの枠を pi から使うことは Anthropic が明確には認めていない。Claude は Claude Code（`claude`・`claude -p`）で使う。計画とブランチのレビューは `codex-review`（`plan-pi`・`branch`）が `claude -p` で行うので、`claude` にもログインする
- 提供元を足すときは、送信先の国と、仕事のコードの扱い（学習への利用）を確かめてから `guard.ts` の `ALLOWED_PROVIDERS` に足す

## モバイル（VPN なし・別のネットワークから）

[Paseo](https://github.com/getpaseo/paseo) を使う。サーバーの daemon が中継（relay）へ外向きにつなぎ、スマホのアプリも中継につなぐので、VPN もポートの開放も要らない。中身は端から端まで暗号化され、中継に見えるのは IP アドレス・時刻・大きさなどだけ。pi をそのまま RPC で動かすので、上の拡張も効く。pi を動かすサーバーで一度:

```sh
npm install -g --prefix ~/.local --ignore-scripts @getpaseo/cli@0.22.4
paseo daemon set-password      # QR コードが漏れても入れないようにする
paseo daemon start             # 止まったままでも QR コードは出るが、読むと timeout になる
paseo daemon pair --relay      # 中継を有効にし、QR コードを出す。スマホのアプリで読む
```

- スマホのアプリの Settings → Notifications → **Hide notification previews** を有効にする（通知は中継を通らず Expo・Apple・Google を通り、既定では内容の抜粋が見える）
- 待ち受けは既定の `127.0.0.1` のままにする。サーバーの再起動の後、アプリは次に `/paseo` か `paseo daemon start` を打つまでつながらない
- **端末で開いている pi をアプリでも操作する**: pi で `/paseo` を打つ（Claude Code の `/remote-control` に当たる。daemon の起動と初回の設定も済ませる）。以後は同じ会話をどちらからでも続けられ、確認と質問は先に答えた方が使われる。端末を閉じればアプリだけで続き、同じ会話を端末で開き直せばまた両方になる（アプリで始めた会話も同じ）
- 限界: 端末で先に答えた確認はアプリに残って見える（押しても何も起きない）。端末の pi につないでいる間は、Paseo が足すツールと、待っている発言の取り消しは使えない

## 限界

- `guard.ts` は確定したツール結果のテキストにある、一部の発行元のトークン・秘密鍵の PEM・URL のパスワードを `[REDACTED]` にする。ファイルの修正には `read` を使う（`read`・`edit`・`write` の結果は変えない）。人の `!`、項目名だけで判別する値、符号化・分割・途中切れの値、列挙外の形式は守れない。画面の途中表示や既存の履歴も対象外。秘密ファイル自体の読み書き拒否は引き続き有効
- URL は ASCII の authority 文字（引用符を除く）を走査し、ホスト名または角括弧付き IPv6 と任意の数値ポートが続くパスワードを伏せる。空のユーザー名も対象。変数参照・書式指定だけのパスワードは変えない。`host:数値` の直後の `&`・`,`・`;` は別フィールドを優先するため、その形に見えるユーザー名とパスワードは守れない。パスワード中の `@` など URL 構文上必要な文字はパーセント符号化が必要で、復号はしない。固定長のトークンは続きに同じ文字種がある場合は伏せない
- pi は起動した人の権限で動く。auto mode と guard は抑止で、隔離ではない（スクリプトの中のコマンドは見えない）。分類モデルは間違えることがあり、判定のたびに ChatGPT の枠を少し使う
- Windows 本体では、`bash` ツールと `!` は Git Bash で動く。`python` ツールの Python が自分で落ちたとき、そこから起動した子は残る（時間切れと中断では止まる）。導入は [windows/README.md](../../windows/README.md)
