# config/agents

- `config/agents/AGENTS.md`: `~/.claude/CLAUDE.md`・`~/.codex/AGENTS.md`・`~/.pi/agent/AGENTS.md` にリンクする。全プロジェクト共通の指示（Claude Code・pi・Codex で 1 本。読み替えも書く）
- `config/agents/skills/issue` `config/agents/skills/wrap-up`: `~/.claude/skills/…` と `~/.agents/skills/…`（Codex と pi が読む）にリンクする。Linear の記録の skill（`/issue ARK-nn` で issue から始める、`/wrap-up` で統合の前に結果を振り分けて残す）
- `config/agents/skills/handoff`: `~/.claude/skills/handoff` だけにリンクする（pi では拡張が受け持つ）。herdr の中で clear して続ける skill（`config/herdr/README.md` の「常時起動サーバー」）
- `config/agents/WORKFLOW.md`: 開発ワークフローの案内（リンクしない）。AGENTS.md と skill の流れを、簡易版（フェーズの表・人がすること）と詳細に分けて書く。正本は AGENTS.md・skill・`bin/integrate`・`bin/codex-review`
