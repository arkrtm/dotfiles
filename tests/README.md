# tests

コミットの前に `sh scripts/check`。追加で何を通すかは [CLAUDE.md](../CLAUDE.md)。
Windows 本体では `sh scripts/check` が通らないので、代わりに `pwsh -NoProfile -File windows/tests/run.ps1` と、変更箇所に対応する個別の検査を実行する。Linux の検査は PR の CI で確かめる。

- `V=1 sh tests/acceptance/<名前>.sh` で 1 本だけ、通った項目も出して実行する
- 環境の都合で走らせない検査は `省いた …` と出る。道具（nvim・tmux・pi など）が PATH に無いと省かれるので、`install.sh` を済ませた端末で通す
- 受け入れ検査は同時に走る。INT を送る検査は `acceptance.sh` の `SERIAL` に入れる（後ろで走らせた子は INT を無視して始まるため）

## GitHub の main の保護

`integrate` が main へ直接 push するので、PR も CI も必須にせず、強制 push と削除だけを禁じる。リポジトリごとに一度:

```sh
gh api -X PUT repos/arkrtm/dotfiles/branches/main/protection --input - <<'EOF'
{"required_status_checks":null,"enforce_admins":false,"required_pull_request_reviews":null,"restrictions":null,"required_linear_history":true,"allow_force_pushes":false,"allow_deletions":false}
EOF
gh api -X PATCH repos/arkrtm/dotfiles -F allow_rebase_merge=true -F allow_squash_merge=false -F allow_merge_commit=false -F delete_branch_on_merge=true -F allow_auto_merge=false
```
