# config/pi

[pi](https://pi.dev) の設定。Claude Code から移る先のコーディングエージェント（移行中は両方使える。Claude Code の設定は `config/claude`）。

- `settings.json`: 既定のモデルと package。**リンクせず**、`install.sh` が `~/.pi/agent/settings.json` に結合する（pi 自身が書き込むため）。ここにあるキーは install のたびにここの値に戻る
- `mcp.json`: Linear の MCP。`subagents.json`・`agents/*.md`: サブエージェントの役（plan・impl・verify・explore）とモデル
- `extensions/*.ts`: 自作の拡張。1 ファイルずつリンクする（herdr が同じ場所に自分のファイルを書くため）。足したら `install.sh` の LINKS にも足す
  - `handoff.ts`: 引き継ぎを tinymemory に保存 → 新しいセッション → 続きを自動で始める。pi の中で完結し、herdr・ssh・モバイルのどこからつないでも同じ。文脈が 60% か 240k トークンを超えると促す。人は `/handoff` で始められる。間に合わず自動 compaction になったら、その要約を tinymemory に残す
  - `guard.ts`: `git push` などの直接の統合、秘密のファイルの読み書き、integrate setup の無いリポジトリでの編集を止める。**許可した提供元（`ALLOWED_PROVIDERS`）以外のモデルには送らない**。サブエージェントにも効く
  - `status.ts`: tmux のウィンドウ名に状態を出す
- 指示は `config/agents/AGENTS.md`、skill は `~/.agents/skills`（Codex と共通）を読む

package（版は固定。上げるときは `settings.json` を直して `install.sh`）: pi-tinymemory（記憶の注入）、superpowers、ponytail、`@tintinweb/pi-subagents`（`Agent` ツール）、pi-web-search（モデルの提供元の検索を使う）。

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
- Windows には置かない（`windows/` は Claude Code と Codex だけ）
