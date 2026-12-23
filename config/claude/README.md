# config/claude

新しい端末では `install.sh` の後に、順に: `claude plugin marketplace add anthropics/claude-plugins-official` → `claude plugin install superpowers@claude-plugins-official` → `claude plugin marketplace add arkrtm/tinymemory` → `claude plugin install tinymemory@tinymemory` → `claude plugin marketplace add DietrichGebert/ponytail` → `claude plugin install ponytail@ponytail`（`settings.json` の宣言だけでは入らない）。

更新は `claude plugin marketplace update <marketplace>` → `claude plugin update <plugin>`。新しいセッションから効く。

## 罠

- `settings.json` は `~/.claude/settings.json` の実体。壊すと Claude Code の設定がすべて読めなくなるので、直したら `sh tests/static.sh`
- 禁止の規則は前方一致の抑止で、隔離ではない（`git -C . push` は捕らえない）。確かな関門は `integrate` 自身
- `.env.*` の例外（`!`）は今のディレクトリからの規則にしか効かない。そのため `.env` だけ、どの深さでも読めないようにしている
- 状態は herdr が画面から読む。`herdr integration install claude` は実行しない（リンク先のこのリポジトリの `settings.json` を書き換える）
- モバイル（`remoteControlAtStartup`）は claude.ai のログインが要り、`DISABLE_TELEMETRY`・`DO_NOT_TRACK` があると使えない
- ステータスラインのアイコンは Nerd Fonts 3.5.0 以降
- `LIVE=1 sh tests/acceptance/claude-config.sh` は、本物の `claude -p` で上の手順を確かめる（haiku を 1 回呼ぶ）
