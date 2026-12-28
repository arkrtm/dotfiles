# config/agents

- `AGENTS.md`: Claude Code・pi・Codex が毎回読む共通の指示。読む量がそのまま毎回の費用になるので、`tests/static.sh` が大きさの上限を決めている。足すなら何かを引く。機械的に防げることは、書かずにテストや lint にする
- `skills/`: Linear の記録（`issue`・`wrap-up`）、Claude Code の引き継ぎ（`handoff`。pi は自動の compaction で続くので使わない）、理解を確かめる口頭試問（`grill`）、失敗から学んで同じミスを防ぐ（`reflect`）、あいまいな依頼を要件とタスクにする（`shape`）
- `WORKFLOW.md`: 上の 2 つと `bin/integrate`・`bin/codex-review` を合わせた流れの、人向けの案内
