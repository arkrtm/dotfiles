# サーバーの端末の pi

自分のサービスを動かす mac（MacBook Air M4・32 GB を想定）でだけ、pi をローカルの LLM で動かし、Discord から使う。ほかの端末の pi は変わらない。

```
Discord ── bin/pi-discord ── pi（RPC） ── oMLX（127.0.0.1:8000） ── Qwen3.6-35B-A3B
```

`install.sh --server` で入る。宣言は `dotfiles.server.toml`、手順は `setup/server.sh`。サーバーであることは `~/.config/dotfiles/server` が覚えている。

## 導入

1. Homebrew を入れる。`~/.ssh/config` に書いた接続先は `~/.ssh/config.local` に移す（`install.sh` が元のファイルを `*.bak.<日時>` に退避し、置き換える）
2. `~/dotfiles/install.sh --server`。モデル（約 19 GB）も取得する
3. [Discord の Developer Portal](https://discord.com/developers/applications) で Bot を作る。**ほかの Bot と token を共用しない**（両方が同じ発言に答える）
   - Bot → **Message Content Intent** を有効、**Public Bot** を無効にする
   - OAuth2 → `bot` で、View Channels・Send Messages・Send Messages in Threads・Read Message History を付けて、自分のサーバーに招く
4. `~/.config/pi-discord/config.json` を書いて `chmod 600` する。ID は開発者モードを有効にし、右クリックでコピーする（文字列で書く）

   ```json
   {
     "token": "<Bot の token>",
     "users": ["<自分のユーザー ID>"],
     "channels": { "<チャンネル ID>": "~/services" }
   }
   ```
5. `dotf run server`

スクリプトからの通知は `pi-discord send <文>`（最初のチャンネルに投稿する。pi もモデルも要らない）。

チャンネルに普通に書けば答える。作業中に書けば割り込みになる。`!stop` で止め、`!new` で新しい会話にする。auto mode などの確認はボタンで答える。

origin のあるリポジトリを編集させるには、先に一度 `integrate setup` する（しないと guard が編集を止める）。

## モデル

`Qwen3.6-35B-A3B-oQ3.5e-mtp`（Apache 2.0、メモリに載る重みは約 17 GiB）。同時に動くのは 3B だけの MoE なので、この mac でも速い（M4・32 GB で約 50 tok/s）。

- 4 bit 版（`oQ4e-mtp`、約 21 GiB）は、Docker の VM と同居すると 32 GB に収まらない
- Qwen4-35B-A3B は使わない。日本語の答えに英語や中国語が混ざる（この mac で 8 件中 7 件。Qwen3.6 は 0 件）。量子化していない本家のものでも同じ報告がある
- 考える量は選べず、考える（`high`）か考えない（`off`）かだけ
- `memory_guard_tier` は `aggressive`。`balanced` では、Docker の VM（6 GB）と並べると、短い発言でも `prefill_memory_exceeded` で断られた。それでも出るときは、この mac のブラウザなどを閉じるか、VM のメモリを減らす
- MTP（投機的な生成）は切ってある。メモリが増え、32 GB の端末では長い文脈の要求が断られた報告がある
- 文脈は 64K まで（モデルは 256K まで扱える）。長くするなら `config/omlx/model_settings.json` と `models.json` を一緒に直す
- auto mode の判定も同じモデルを `judge` の名前で、考えさせずに使う。メモリは増えない。判定は GPT より弱いので、消えて困るものは別に控えを取る
- 検索（`web_search`）は OpenAI を使うので、使うなら pi で `/login` する。URL の取得は無しで動く

## 罠

- `users` に入れた人は、この mac で起動した人の権限でコマンドを動かせる。自分だけにし、アカウントの 2 要素認証を有効にする
- モデルへの送信は端末の外に出ないが、Discord に出た発言（コードの引用も）は Discord に残る
- 常駐は mac の画面でログインしている間だけ動く。再起動の後は、ログインするまで止まっている（自動ログインは FileVault と両立しない）
- 閉じたまま動かすなら `sudo pmset -a disablesleep 1`（電源につないでおく。熱がこもるので、長い作業は遅くなる）
- 控えを取るもの: `~/.config/pi-discord/`（token を含む）・`~/.local/state/pi-discord/`（会話）・tinymemory の記憶
- oMLX のアプリの画面からサーバーを起動しない（常駐とポートがぶつかる）。状態は http://127.0.0.1:8000/admin で見る
- 設定を変えたら `launchctl kickstart -k gui/$(id -u)/dotfiles.omlx`（Discord は `dotfiles.pi-discord`。作業中の pi も止まる）。plist を変えたら `launchctl bootout gui/$(id -u)/dotfiles.<名前>` の後に `dotf run server`
- 記録は `~/Library/Logs/omlx.log`・`~/Library/Logs/pi-discord.log`
- やめるとき: 2 つを `launchctl bootout` し、`~/Library/LaunchAgents/dotfiles.*.plist`・`~/.config/dotfiles/server`・`~/.pi/agent/models.json` を消して `install.sh`

## 入れなかったもの

| もの | 理由 |
| -- | -- |
| `piscord` | pi 0.86 未満だけに対応。`pi -p` で動かすので、確認に答えられない |
| `pi-subagents` | 役のモデルが ChatGPT のもの。1 つのモデルを並べて動かしても速くならない |
| ponytail・画面のための package | 文脈を軽く保つ（最初の読み込みが遅い）。Discord では画面を使わない |
