# config/pi

[pi](https://pi.dev) は主に使うコーディングエージェント。Claude Code と同じ指示・skill・記憶で動く。

- `settings.json` はリンクせず結合する（pi も書き込むため）。ここにあるキーは `install.sh` のたびにここの値に戻る。package の版もここで固定する
- `extensions/` の拡張は 1 つずつ `dotfiles.toml` でリンクする（herdr が同じ場所に自分のファイルを書くため）。変えたら `sh tests/acceptance/pi.sh`
  - `remember.ts`: 文脈が埋まると pi が自分で要約に替えて作業を続けるので（herdr の外でもスマホからでも）、その要約を tinymemory にも残す。GPT は入力が 272k トークンを超えると単価が上がるので、窓が 500k のモデルは 240k で要約する（`settings.json` の `compaction`）。すぐ空けたければ `/compact`
  - `guard.ts`: 直接の push、秘密のファイル、**許可していない提供元のモデル**（`ALLOWED_PROVIDERS`）を止める。サブエージェントにも効く
  - `status.ts`: tmux のウィンドウ名に状態を出す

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
paseo daemon set-password      # QR コードが漏れても入れないようにする
paseo daemon pair --relay      # 中継を有効にし、QR コードを出す。スマホのアプリで読む
```

- スマホのアプリの Settings → Notifications → **Hide notification previews** を有効にする（通知は中継を通らず Expo・Apple・Google を通り、既定では内容の抜粋が見える）
- 待ち受けは既定の `127.0.0.1` のままにする。サーバーの再起動の後は `paseo daemon start` を実行する
- Paseo のエージェントは herdr の pane とは別のプロセス。端末で始めたセッションは Paseo の import で取り込む

## 限界

- pi には承認の確認が無く、起動した人の権限で動く。guard は抑止で、隔離ではない（別名やスクリプトの中のコマンドは見えない）
- Windows には置かない
