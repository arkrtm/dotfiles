# config/pi

[pi](https://pi.dev) は主に使うコーディングエージェント。Claude Code と同じ指示・skill・記憶で動く。

- `settings.json` はリンクせず結合する（pi も書き込むため）。ここにあるキーは `install.sh` のたびにここの値に戻る。package の版もここで固定する
- `extensions/` の拡張は 1 つずつ `dotfiles.toml` でリンクする（herdr が同じ場所に自分のファイルを書くため）
- 変えたら `PACKAGES=1 sh tests/acceptance/pi.sh`（本物の package も入れて、偽のモデルで動かす。課金なし）

| したいこと | 使うもの |
| -- | -- |
| 実行の前の安全の確認 | `pi-automode`（Claude Code の auto mode に当たる。規則 → `gpt-6-luna` の判定 → 答えを読めなければ止める）と `guard.ts`（push・秘密のファイル・**許可していない提供元のモデル**を必ず止める） |
| 文脈を軽く保つ | `context.ts`: 区切りでモデルが自分の要約に置き換えて続ける（`compact`）。使わなくても、埋まれば pi が要約する。要約は tinymemory にも残る。内訳は `/context` |
| サブエージェント | `pi-subagents` と `agents/` の 4 つの役 |
| web の検索と取得 | `pi-web-access`。検索は OpenAI だけ、取得はこの端末から直接（`web-search.json`） |
| 質問・TODO | `ask_user_question`（スマホでも選べる）・`todo`（`/todos`） |
| 脇道の質問 | `/btw 質問`（会話に残さない） |
| Python | `python.ts`: 変数の残る Python と、`.py` を直した直後の `ruff` |
| スマホからの操作 | `paseo.ts`: 端末で開いている pi を Paseo のアプリからも操作する（下） |
| 日本語 | `japanese.ts`: 日本語でない応答を書き直させる |
| 開発の流れ・簡潔さ・記憶 | superpowers・ponytail・`pi-tinymemory` |

- auto mode に止められた操作を通すには、普通の発言で「〜してよい」と伝える（質問の選択肢への答えは許可に数えない）。判定なしで通すコマンドと、必ず聞くコマンドは `automode.json`
- GPT は入力が 272k トークンを超えると単価が上がるので、窓が 500k のモデルは 240k で要約する（`settings.json` の `compaction`）
- 検索の package には中国の提供元も入っている。`allowedProviders` を広げない

## 新しい端末

`install.sh` の後に一度:

```sh
pi          # 初回に package を取得する。/login で ChatGPT（openai-codex）にログインし、/mcp で linear を認可する
herdr integration install pi   # herdr を使う端末だけ
```

- pi から Anthropic のモデルは使わない（guard が止める）。API は従量課金で、サブスクの枠を pi から使うことは Anthropic が明確には認めていない。Claude は Claude Code（`claude`・`claude -p`）で使う
- 提供元を足すときは、送信先の国と、仕事のコードの扱い（学習への利用）を確かめてから `guard.ts` の `ALLOWED_PROVIDERS` に足す

## モバイル（VPN なし・別のネットワークから）

[Paseo](https://github.com/getpaseo/paseo) を使う。サーバーの daemon が中継（relay）へ外向きにつなぎ、スマホのアプリも中継につなぐので、VPN もポートの開放も要らない。中身は端から端まで暗号化され、中継に見えるのは IP アドレス・時刻・大きさなどだけ。pi をそのまま RPC で動かすので、上の拡張も効く。pi を動かすサーバーで一度:

```sh
npm install -g --prefix ~/.local --ignore-scripts @getpaseo/cli@0.22.4
paseo daemon start
paseo daemon config set agents.providers "{\"pi\":{\"command\":[\"$HOME/.local/bin/pi-paseo\"]}}"   # 端末の pi も操作できるようにする（ほかの提供元の設定があれば一緒に書く: config get agents.providers）
paseo daemon restart
paseo daemon set-password      # QR コードが漏れても入れないようにする
paseo daemon pair --relay      # 中継を有効にし、QR コードを出す。スマホのアプリで読む
```

- スマホのアプリの Settings → Notifications → **Hide notification previews** を有効にする（通知は中継を通らず Expo・Apple・Google を通り、既定では内容の抜粋が見える）
- 待ち受けは既定の `127.0.0.1` のままにする。サーバーの再起動の後は `paseo daemon start` を実行する
- **端末で開いている pi をアプリでも操作する**: pi で `/paseo` を打つか、アプリの import で選ぶ。以後は同じ会話をどちらからでも続けられ、確認と質問は先に答えた方が使われる。端末を閉じればアプリだけで続き、同じ会話を端末で開き直せばまた両方になる（アプリで始めた会話も同じ）
- 限界: 端末で先に答えた確認はアプリに残って見える（押しても何も起きない）。端末の pi につないでいる間は、Paseo が足すツールと、待っている発言の取り消しは使えない

## 限界

- pi は起動した人の権限で動く。auto mode と guard は抑止で、隔離ではない（スクリプトの中のコマンドは見えない）。分類モデルは間違えることがあり、判定のたびに ChatGPT の枠を少し使う
- Windows には置かない
