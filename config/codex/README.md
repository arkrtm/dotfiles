# config/codex

Codex は計画のレビュー役（pi の計画は Claude が見る）。`install.sh` の後に一度: `codex login` → `codex plugin add superpowers@openai-curated-remote` → `codex` を起動して `/hooks` で tinymemory と ponytail の hook を承認する。

`~/.codex/config.toml` は Codex も書き込むので、リンクせず `config.toml.tera` のキーだけを結合する（Windows は `config.toml.tmpl`。中身は同じに保つ）。**元から消したキーは端末に残る**ので、要らなければ手で消す。

## codex-review

`codex-review plan <計画書>` は Codex が、`codex-review plan-pi <計画書>`（pi の計画）と `codex-review branch [ベース]` は Claude（`claude -p`）が読み取り専用で見る。ベースの既定は `origin/<integrate setup の base>`。

- 指摘は「直す」と「参考」に分かれる。`plan-pi` は最後の行が `REVIEW: DONE` でなければ失敗し、合否も結果も残さない
- `branch` は「直す」が無ければ最後の行が `VERDICT: PASS`。結果は `<git の共通ディレクトリ>/codex-review/` に残り、`integrate` が読む
- 2 回目からは、前回の「直す」が直ったかと `<その HEAD>...<HEAD>` の修正だけを見る。退行は途中の版でなくベースと比べ、同じ原因の別の例は「方式を変えるか、守る範囲を狭める」の 1 件にまとめる。rebase だけで差分の中身が同じなら、呼ばずに前回の PASS を引き継ぐ
- Claude のサブスクの枠だけを使い、API キーは渡さない。枠が切れたら `notify` で止まる。ただし、アカウントで追加の利用（従量）を有効にしていると、枠の後はそちらに請求される
