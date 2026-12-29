#!/bin/sh
# Claude Code の構成の受け入れ検査: settings.json（プラグインの宣言と hook の配線）、skill（issue・wrap-up のリンク）、
# config/claude/README.md の新しい端末の手順、指示と skill に残る安全な手順の要（コマンド・オプション・確かめの名前の語。文の言い回しは見ない）。
# 検証一式（sh tests/static.sh・sh tests/install.sh・sh tests/install-nosudo.sh）は別に実行する。
# LIVE=1 のときだけ、本物の claude -p の新しいセッションでプラグインと skill の見え方を確かめ、空の設定の置き場で config/claude/README.md の
# 新しい端末の手順が通ることも確かめる。permissions の deny が効くこと（haiku をもう 1 回）と、claude doctor が settings.json を読めることも
# 確かめる（haiku を 2 回呼ぶ。課金あり。marketplace の取得にネットワークが要る。
# 本物の設定で claude を動かすので、tmux の中では hook がウィンドウ名と通知に副作用を出す）
#   sh tests/acceptance/claude-config.sh        失敗した項目と要約だけ
#   V=1 sh tests/acceptance/claude-config.sh    通った項目も
#   LIVE=1 sh tests/acceptance/claude-config.sh
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fail=0
ok() { [ -n "${V:-}" ] && echo "ok   $1"; return 0; }
ng() { echo "FAIL $1"; fail=1; }
check() { d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else ng "$d"; fi; }
command -v jq >/dev/null 2>&1 || { echo "FAIL jq が無い（mise で入る）"; exit 1; }

# ---- settings.json: プラグインの宣言と hook の配線（JSON の妥当性と event 名は tests/static.sh）
S="$ROOT/config/claude/settings.json"
check "settings.json の hooks に agent-status・tinymemory の配線がある" \
  sh -c "jq -r '[.hooks[][].hooks[].command] | .[]' '$S' | grep -q agent-status && jq -r '[.hooks[][].hooks[].command] | .[]' '$S' | grep -q tinymemory"
for p in superpowers@claude-plugins-official tinymemory@tinymemory ponytail@ponytail; do
  check "enabledPlugins の $p が true" [ "$(jq -r --arg p "$p" '.enabledPlugins[$p]' "$S")" = true ]
done
check "extraKnownMarketplaces.claude-plugins-official は github の anthropics/claude-plugins-official" \
  [ "$(jq -r '.extraKnownMarketplaces["claude-plugins-official"].source | "\(.source) \(.repo)"' "$S")" = "github anthropics/claude-plugins-official" ]
check "extraKnownMarketplaces.tinymemory は github の arkrtm/tinymemory" \
  [ "$(jq -r '.extraKnownMarketplaces.tinymemory.source | "\(.source) \(.repo)"' "$S")" = "github arkrtm/tinymemory" ]
check "extraKnownMarketplaces.ponytail は github の DietrichGebert/ponytail" \
  [ "$(jq -r '.extraKnownMarketplaces.ponytail.source | "\(.source) \(.repo)"' "$S")" = "github DietrichGebert/ponytail" ]
# ---- permissions・statusLine。integrate setup の上書きと設定の直接の編集を禁止
for r in 'Bash(tinymemory:*)' 'Bash(git diff:*)' 'Bash(codex-review:*)'; do
  check "permissions.allow に $r" jq -e --arg r "$r" '.permissions.allow | index($r)' "$S"
done
for r in 'Bash(git push --force:*)' 'Bash(git push -f:*)' 'Bash(git push --force-with-lease:*)' 'Read(~/.ssh/**)' 'Read(~/.codex/auth.json)' \
  'Bash(git push:*)' 'Bash(gh pr merge:*)' 'Bash(integrate --human-approved:*)' 'Bash(integrate setup --force:*)' 'Edit(~/.config/integrate/**)' \
  'Read(//**/.env)' 'Read(.env.*)' 'Read(!.env.example)' 'Read(!.env.sample)' 'Read(!.env.template)' \
  'Read(//**/*.pem)' 'Read(//**/*.key)' 'Read(//**/*.p12)' 'Read(//**/*.pfx)' \
  'Read(~/.aws/**)' 'Read(~/.config/gh/**)' 'Read(~/.kube/**)' 'Edit(//**/.git/codex-review/**)'; do
  check "permissions.deny に $r" jq -e --arg r "$r" '.permissions.deny | index($r)' "$S"
done
# 除外の !規則は、除く側の Read(.env.*) より後に置かないと効かない
check "permissions.deny で、見本の除外（.env.example・.env.sample・.env.template）は Read(.env.*) より後" \
  jq -e '.permissions.deny as $d | ($d | index("Read(.env.*)")) as $a
    | ["Read(!.env.example)", "Read(!.env.sample)", "Read(!.env.template)"] | all(. as $x | ($d | index($x)) > $a)' "$S"
# 既定のモデルは Opus 5.6 medium（Opus 5.5 以降では最上位の effortLevel は無視されるので modelSettings に書く）
check "settings.json の model が opus[1m]（claude plugin が書き換える形。今の Opus では opus と同じ）" [ "$(jq -r '.model' "$S")" = 'opus[1m]' ]
check "settings.json の modelSettings の claude-opus-5-6 の effortLevel が medium" [ "$(jq -r '.modelSettings["claude-opus-5-6"].effortLevel' "$S")" = medium ]
check "statusLine は ~/.claude/statusline.sh" [ "$(jq -r '.statusLine | "\(.type) \(.command)"' "$S")" = 'command $HOME/.claude/statusline.sh' ]
# check・fmt のフック（scripts/check・scripts/fmt の決まり）と bare の pre-receive はやめた
check "Stop のフックは agent-status と japanese-check だけ（check.sh が無い）" [ "$(jq -r '.hooks.Stop[].hooks[].command' "$S" | tr '\n' ' ')" = '$HOME/.local/bin/agent-status done $HOME/.local/bin/japanese-check ' ]
check "settings.json のフックに check.sh・fmt.sh が無い" sh -c "! jq -r '.hooks[][].hooks[].command' '$S' | grep -qE 'check\.sh|fmt\.sh'"
# integrate setup の無いリポジトリでは会話の始まりに案内し、編集を止める
check "SessionStart に integrate-hook session-start" sh -c "jq -r '.hooks.SessionStart[].hooks[].command' '$S' | grep -qx '\$HOME/.local/bin/integrate-hook session-start'"
check "PreToolUse の Edit|Write|NotebookEdit に integrate-hook pre-edit" \
  [ "$(jq -r '.hooks.PreToolUse[] | select(.matcher == "Edit|Write|NotebookEdit") | .hooks[].command' "$S")" = '$HOME/.local/bin/integrate-hook pre-edit' ]
check "config/claude/hooks・pre-receive とその検査が無い" \
  sh -c "[ ! -e '$ROOT/config/claude/hooks' ] && [ ! -e '$ROOT/config/git/hooks/pre-receive' ] && [ ! -e '$ROOT/tests/acceptance/pre-receive.sh' ]"

# ---- herdr 連携: モバイルは remote-control を常に、文脈の合図、サブエージェントの pane、clear の後の印と片づけ
hk() { jq -r --arg e "$1" '.hooks[$e][]? | .hooks[].command' "$S"; }
check "remoteControlAtStartup が true" [ "$(jq -r '.remoteControlAtStartup' "$S")" = true ]
check "PostToolUse（全ツール）に context-nudge" [ "$(jq -r '.hooks.PostToolUse[] | select(.matcher == null) | .hooks[].command' "$S" | grep -c '^\$HOME/.local/bin/context-nudge$')" = 1 ]
check "応答の言語は日本語" [ "$(jq -r .language "$S")" = japanese ]
check "SubagentStart に agent-pane start" sh -c "printf '%s\n' \"\$1\" | grep -qx '\$HOME/.local/bin/agent-pane start'" _ "$(hk SubagentStart)"
check "SubagentStop に agent-pane stop" sh -c "printf '%s\n' \"\$1\" | grep -qx '\$HOME/.local/bin/agent-pane stop'" _ "$(hk SubagentStop)"
check "SessionStart（startup・resume・clear・fork）に handoff --session-start（compact は同じセッションなので含めない）" \
  sh -c "jq -r '.hooks.SessionStart[] | select(.matcher == \"startup|resume|clear|fork\") | .hooks[].command' '$S' | grep -qx '\$HOME/.local/bin/handoff --session-start'"
check "SessionStart（startup・resume・clear・compact・fork）に claude-env（Bash ツールの PATH に mise の shims）" \
  [ "$(jq -r '.hooks.SessionStart[] | select(.matcher == "startup|resume|clear|compact|fork") | .hooks[].command' "$S")" = '$HOME/.local/bin/claude-env' ]
check "SessionStart（clear）に agent-pane cleanup" [ "$(jq -r '.hooks.SessionStart[] | select(.matcher == "clear") | .hooks[].command' "$S")" = '$HOME/.local/bin/agent-pane cleanup' ]
check "SessionEnd に agent-pane cleanup" sh -c "printf '%s\n' \"\$1\" | grep -qx '\$HOME/.local/bin/agent-pane cleanup'" _ "$(hk SessionEnd)"

# ---- skill は issue・wrap-up・handoff。dotfiles.tomlにある。グローバルの gitignore も
check "config/agents/skills は grill・handoff・issue・reflect・shape・wrap-up だけ" [ "$(ls "$ROOT/config/agents/skills" | tr '\n' ' ')" = "grill handoff issue reflect shape wrap-up " ]
links="$(sh "$ROOT/tests/links.sh")"
check "dotfiles.tomlを読めた" [ -n "$links" ]
for s in issue shape wrap-up; do
  for d in .claude/skills .agents/skills; do
    check "dotfiles.tomlに skill の ${s}（${d}）がある" sh -c "printf '%s\n' \"\$1\" | grep -q '^config/agents/skills/$s  *$d/$s\$'" _ "$links"
  done
done
# handoff は Claude Code の skill（herdr と Claude Code の clear に依る）なので ~/.claude/skills だけ
check "dotfiles.tomlに skill の handoff（.claude/skills）があり、.agents/skills には無い" \
  sh -c "printf '%s\n' \"\$1\" | grep -q '^config/agents/skills/handoff  *.claude/skills/handoff\$' && ! printf '%s\n' \"\$1\" | grep -qF ' .agents/skills/handoff'" _ "$links"
for d in .claude/CLAUDE.md .codex/AGENTS.md .pi/agent/AGENTS.md; do
  check "dotfiles.tomlにグローバル指示（${d}）がある" sh -c "printf '%s\n' \"\$1\" | grep -q '^config/agents/AGENTS.md  *$d\$'" _ "$links"
done
check "dotfiles.tomlにグローバルの gitignore（config/git/ignore）がある" sh -c "printf '%s\n' \"\$1\" | grep -q '^config/git/ignore  *\.config/git/ignore\$'" _ "$links"
check "config/git/ignore は .superpowers/ を除外する" grep -qx '\.superpowers/' "$ROOT/config/git/ignore"

# ---- 指示と skill の規則が残っている。規則 1 つごとに、その規則の行だけにある語（コマンド・オプション・名前）を 2〜4 つ選び、
#      どれか 1 行にすべてがそろうかを見る（ほかの行の語で通らない）。文の言い回しは見ない（言い換えでは落ちず、規則の行ごと消えたら落ちる）。
#      規則を変えたら、ここの語も変える
C="$ROOT/config/agents/AGENTS.md"; WU="$ROOT/config/agents/skills/wrap-up/SKILL.md"; IS="$ROOT/config/agents/skills/issue/SKILL.md"
HO="$ROOT/config/agents/skills/handoff/SKILL.md"
# rule <説明> <ファイル> <語>…: ファイルのどれか 1 行に、語がすべてある
rule() {
  rd="$1" rf="$2"; shift 2
  # ファイルは awk の引数で読む（開けなければ awk が失敗し、検査も落ちる）
  check "${rd}（$(printf '「%s」' "$@") が 1 行に）" awk 'BEGIN { for (i = 2; i < ARGC; i++) w[i] = ARGV[i]; n = ARGC - 1; ARGC = 2 }
    { for (i = 2; i <= n; i++) if (index($0, w[i]) == 0) next; found = 1; exit }
    END { exit !found }' "$rf" "$@"
}
# absent <説明> <ファイル> <語>: 消した規則や古い記述が戻っていない
absent() { check "$1" sh -c '! grep -qF -- "$2" "$1"' _ "$2" "$3"; }
for h in 作業の哲学 規約 レビュー モデルの割り当て Git Linear スクリーンショット; do check "グローバル指示に「${h}」の節がある" grep -Eq "^#+ .*$h" "$C"; done
# 作業の哲学・規約・読み替え
rule "グローバル指示: 優先順位" "$C" '正しさと堅牢さ' '読みやすさ' 'コードの少なさ'
rule "グローバル指示: 開発の手順は superpowers の skill" "$C" '開発の手順' 'superpowers の skill に従う'
rule "グローバル指示: 置き換える skill の表" "$C" '次の skill は、この指示の方法に置き換える'
rule "グローバル指示: brainstorming は /issue の合意" "$C" '| brainstorming |' '`/issue` の要件と受け入れ条件の合意'
rule "グローバル指示: using-git-worktrees は /issue の worktree" "$C" '| using-git-worktrees |' '`/issue` が作る worktree'
rule "グローバル指示: 計画の実行はモデルの割り当て" "$C" '| subagent-driven-development・executing-plans |' '「モデルの割り当て」の表' 'タスクごとに実装と検証'
rule "グローバル指示: requesting-code-review は codex-review" "$C" '| requesting-code-review |' '`codex-review`'
rule "グローバル指示: finishing-a-development-branch は integrate" "$C" '| finishing-a-development-branch |' '`integrate`' '`/wrap-up`'
rule "グローバル指示: 検証はテストを TDD で" "$C" '**検証**' 'superpowers の TDD'
rule "グローバル指示の読み替え: skill の呼び出し" "$C" 'skill の呼び出し' '`/issue`' '`$issue`'
rule "グローバル指示の読み替え: 選択肢での質問" "$C" '選択肢での質問' AskUserQuestion '番号'
rule "グローバル指示の読み替え: 会話の区切り" "$C" '会話の区切り' '`/clear`' 'handoff skill' '`/new`'
rule "グローバル指示: Python は uv" "$C" 'Python' '`uv`' '`uv run`'
rule "グローバル指示: 作業中の保存は relay" "$C" 'remember skill' '--tags relay' '`ARK-nn` で始める'
rule "グローバル指示: 訂正・FAIL・2 回目の失敗は reflect で防ぐ" "$C" 'レビューの FAIL' '2 回目' 'reflect skill' 'lint' 'テスト'
rule "グローバル指示: 失敗はエラーを読み、同じ条件の最小の再現で原因を確かめ、最後まで進める" "$C" 'エラーを読み' '本番と同じ条件の最小の再現' '原因を確かめてから直し' '最後まで進める'
rule "グローバル指示: 人に返す場面を限り、操作をコマンドまで示して止まらない作業は続ける" "$C" '人に返すのは' '要件の判断' '権限やログイン' '検査を弱める' '指示が人を待つと決めた' 'コマンドまで示し' '止まらない作業は続ける'
# レビュー
rule "グローバル指示: 指摘は「直す」と「参考」に分け、FAIL は「直す」だけ" "$C" 'codex-review' '「直す」と「参考」に分ける' 'FAIL の理由になるのは「直す」だけ'
rule "codex-review の分け方: 起こりにくい入力は「参考」" "$ROOT/bin/codex-review" '実際には起こりにくい' '「参考」'
rule "codex-review の分け方: 既存の振る舞いの退行は入力が珍しくても「直す」、要件で変えた振る舞いと対象の環境の外は「参考」" "$ROOT/bin/codex-review" '既存の振る舞いの退行' '入力が珍しくても「直す」' '要件で変えると決めた振る舞い' '対象の環境の外' '書かれていなければ検査が動く環境' '捨てずに「参考」に書く'
rule "グローバル指示: 計画のレビューは 1 回だけ" "$C" 'codex-review plan <計画書>' '1 回だけ' 'やり直さない'
rule "グローバル指示: pi の計画のレビューは plan-pi（Claude）で、Codex は使わない" "$C" 'codex-review plan-pi <計画書>' 'Codex は使わない'
rule "グローバル指示: 自分で直せる原因で計画のレビューの結果が出なければ、数えず一度だけ再試行" "$C" '自分で直せる原因' '結果に数えず' '一度だけ再試行'
rule "グローバル指示: plan-pi と branch は枠切れ・未ログインで再試行も代用もせず人を待つ" "$C" '`codex-review branch`' '`codex-review plan-pi`' 'レビューが止まりました' '再試行せず' '別のモデルに替えたりせず' '人を待つ'
rule "グローバル指示: モデルの表の計画のレビューに pi の plan-pi" "$C" '| 計画のレビュー |' '`codex-review plan-pi`'
rule "グローバル指示: ブランチのレビューは PASS まで、2 回目からは前回の指摘と差分" "$C" '`codex-review branch`' 'origin/<integrate setup の base>' 'VERDICT: PASS' '前回の「直す」が直ったか' 'その後の修正の差分だけ'
rule "グローバル指示: 「参考」は issue の本文に" "$C" '「参考」の指摘は直さず' 'issue の本文に書く'
rule "グローバル指示: rebase や取り込みだけなら PASS を引き継ぎ、取り込みと修正が重なればレビューは全体" "$C" '`codex-review branch`' 'rebase や取り込み（merge）だけで差分の中身が前回の PASS と同じなら' '全体を見直す'
rule "グローバル指示: 2 往復で通らなければ notify（ブランチのレビュー）" "$C" '`codex-review branch`' '2 往復で PASS にならなければ' 'notify'
rule "グローバル指示: ブランチのレビュー役は Claude で、枠が切れたら人を待つ" "$C" '| ブランチのレビュー |' 'Claude の別セッション' '`opus` high'
rule "グローバル指示: レビューが止まったら別のモデルに替えず人を待つ" "$C" 'レビューが止まりました' '別のモデルに替えたりせず' '人を待つ'
rule "グローバル指示: 入力の形から推測する処理は、守る範囲と限界を書く" "$C" '推測' '守る範囲と限界' 'コードの近くか README に書く'
rule "グローバル指示: 方式の見直しの指摘は、例を個別に直さず設計に戻る" "$C" '「方式を変えるか、守る範囲を狭める」' '個別に直さず' '設計に戻る'
WF="$ROOT/config/agents/WORKFLOW.md"
rule "開発の流れ: 方式の見直しの指摘は、表のブランチのレビューで設計に戻る" "$WF" '| ブランチのレビュー |' '「方式を変えるか、守る範囲を狭める」' '個別に直さず' '設計（4）に戻る'
rule "開発の流れ: 図にブランチのレビューから計画へ戻る線がある" "$WF" 'G -- 方式の見直しは設計に戻る --> C'
# 小さな変更
rule "グローバル指示: 小さな変更の範囲（超えたら通常の手順）" "$C" '**小さな変更**' 'issue が無く' '要件が明確' '3 ファイル・50 行' '`bin/`' 'フック' '権限' 'データの形' '公開 API' '超えたら通常の手順'
rule "グローバル指示: 小さな変更で省くもの" "$C" '**小さな変更**' 'issue・計画とそのレビュー・サブエージェント・統合前の `/wrap-up` を省き'
rule "グローバル指示: 小さな変更でも省かないもの" "$C" '**小さな変更**' 'worktree を作って' 'TDD' '`codex-review branch`' '`integrate`' 'wrap-up skill の 5 の 1 と 4' 'マージまで worktree を残す' '「参考」は最後の報告に'
# モデルの割り当て
rule "グローバル指示: 設計・計画のモデル" "$C" '| 設計・計画 |' '`opus`・`high`'
rule "グローバル指示: 実装のモデル" "$C" '| 実装（plan のタスクごと） |' '`sonnet`・`medium`'
rule "グローバル指示: 検証のモデル（実装と別の担当）" "$C" '| 検証（受け入れ条件' '実装と別のサブエージェント' '`opus`・`high`'
rule "グローバル指示: 広い検索のモデル" "$C" '| 広い検索 |' '`model: haiku`'
rule "グローバル指示: Agent の description は役割名" "$C" 'Agent の description は役割名' '`plan`' '`impl`' '`verify`' '`explore`'
# Git
rule "グローバル指示: integrate setup" "$C" '`integrate setup`' '`integrate setup --show`' '`--force`'
rule "グローバル指示: kind=pr は PR を出した後 rebase せず、git merge で取り込む" "$C" '`pr`' 'PR を出した後は rebase せず' '`git merge origin/<最上位>` で取り込む'
absent "グローバル指示: kind=pr で最上位が進んでも人に聞かない（取り込む）" "$C" '進んで止まったら人に聞く'
rule "グローバル指示: kind=pr で PR のブランチをチームが進めたら git merge で取り込む" "$C" '`pr`' 'PR のブランチを進めたら' 'Update branch・直接のコミット' '`git merge origin/feature/<作業内容>` で取り込む'
rule "グローバル指示: PR の人の指摘と CI を読み、コミットを足して直す" "$C" '`pr`' '`gh pr view --comments`' '`gh pr checks`' 'コミットを足して integrate をやり直す'
rule "グローバル指示: ブランチと worktree の作り方" "$C" 'feature/<作業内容>' 'worktree add --no-track' '.worktrees/' 'origin/<最上位>'
rule "グローバル指示: コミットは構造と振る舞いを分ける" "$C" '`refactor:`' '`feat:`' 'テストと実装は同じコミット'
rule "グローバル指示: Linear と superpowers の情報はリポジトリに書かない" "$C" 'Linear と superpowers の情報（' 'issue 番号' '受け入れ条件の番号' 'プロジェクトや文書の名前' 'spec・plan の中身やパス' 'Task の番号' 'skill の名前' 'リポジトリに入るもの' '指示ファイル' 'ブランチ名' '書かない'
rule "グローバル指示: 理由は番号やパスで指さず文を書く、issue 番号は integrate が止める" "$C" '理由が要る所には理由の文を書く' 'README などに書くのは構わない' 'integrate が止める'
rule "グローバル指示: dotfiles の例外" "$C" 'dotfiles だけは' '使い方の説明と設定' '実際の番号は書かない'
rule "グローバル指示: .superpowers/ はリポジトリから除外" "$C" '`.superpowers/`' 'グローバル gitignore' '全リポジトリから除外'
rule "グローバル指示: 統合の前の順番" "$C" '統合の前の順番' 'git rebase origin/<最上位>' 'PR を出す前だけ' '出した後は `git merge origin/<最上位>`' '`codex-review branch` → `integrate`' 'setup の test は integrate が実行する'
rule "グローバル指示: 統合は integrate だけ" "$C" '統合は `integrate` だけ' '`gh pr merge`' 'integrate --human-approved'
rule "グローバル指示: 秘密か issue 番号で止まったらコミットを作り直す" "$C" '秘密か issue 番号で止まったら' '含むコミットを作り直す'
rule "グローバル指示: 強制 push はしない" "$C" '強制 push はしない'
# Linear
rule "グローバル指示: issue は /issue で始める" "$C" '`/issue ARK-nn` で始める'
rule "グローバル指示: 本文が正本、plan は .superpowers/plans/" "$C" '本文が正本' '`<元>/.superpowers/plans/' 'worktree の削除で消える' 'docs/superpowers/' '作らない'
rule "グローバル指示: 状態" "$C" 'In Progress' '未マージ' 'Done'
rule "グローバル指示: PR を出したら In Review（無ければ In Progress とマージ待ちのコメント）で次の issue へ" "$C" 'PR を出したら In Review' 'In Progress のまま' 'マージ待ち' '次の issue に進んでよい'
rule "グローバル指示: wrap-up は統合の前に作業ブランチの上で、コメントは結果だけ" "$C" '統合の前に、作業ブランチの上で `/wrap-up`' 'コメントはコミットと、検証のコマンドと結果だけ' '決定と参考は本文に書く'
rule "グローバル指示: 将来やること・見送ったことは Backlog" "$C" '見送った' 'Backlog'
rule "グローバル指示: Linear が使えないときは .superpowers/tasks/" "$C" 'Linear が使えない' '.superpowers/tasks/<短い名前>.md'
# スクリーンショット
rule "グローバル指示: スクショは Windows の Screenshots の最新" "$C" 'ls -t /mnt/c/Users/*/Pictures/Screenshots/*.png | head'
rule "グローバル指示: WSL 以外ではスクショを見られない" "$C" 'WSL 以外' 'そう伝える'
absent "グローバル指示に経緯（harness）が無い" "$C" harness
absent "グローバル指示に Karpathy の全文が無い" "$C" 'Karpathy guidelines'
# shellcheck disable=SC2088 # 文字の ~ を探す（展開しない）
absent "グローバル指示に古いスクショの転送が無い" "$C" '~/screenshots'
# skill
rule "issue: worktree は .worktrees/ に origin/<最上位> から" "$IS" '.worktrees/<作業内容>' 'origin/<最上位>' '--no-track' 'ブランチ: feature/<作業内容>'
rule "issue: 登録済みの worktree へ移る" "$IS" 'git worktree list' '登録済み'
rule "issue: 計画の全文は元のチェックアウトに" "$IS" '元のチェックアウトの `.superpowers/plans/' 'worktree の中に置かない'
rule "issue: コメントの節目はグローバル指示に従う" "$IS" 'コメントの節目' 'グローバル指示の Linear の節'
rule "issue: PR を読む gh は確かめずに使える" "$IS" 'allowed-tools:' 'Bash(gh pr view:*)' 'Bash(gh pr checks:*)'
rule "issue: PR がある issue の再開は人の指摘（行の指摘も）と CI を読み、コミットを足して直す" "$IS" '`gh pr view feature/<作業内容> --comments`' '--paginate' 'repos/{owner}/{repo}/pulls/<番号>/comments' '`gh pr checks feature/<作業内容>`' 'rebase しない'
rule "issue: PR の番号は gh pr view の number から" "$IS" '--json state,mergeable,number' '`number`' '<番号>'
rule "issue: 直すものが無ければ「PR を確認した」とコメントして In Review のまま次の作業へ" "$IS" '直すものが無ければ' 'すぐに' '「PR を確認した（<控えた時刻>）」' 'In Review のまま' '次の作業へ' 'wrap-up の 5 の 5'
rule "issue: 指摘と CI を読む前に時刻を控え、直したときは 9 へ進んで integrate の後にその時刻でコメントする" "$IS" '読む前に今の時刻を控え' '直したときは 9 へ進み' 'integrate の後に'
absent "issue: 指摘の判定にコミットの時刻を使わない" "$IS" '最新のコミットより前'
rule "issue: PR が衝突していれば取り込む" "$IS" '`CONFLICTING`' '`git merge origin/<最上位>`'
absent "issue: gh api は allowed-tools に入れない（書き込みもできる）" "$IS" 'Bash(gh api'
rule "issue: 完了時、pr のマージ待ちは In Review にして次の作業へ" "$IS" 'もう一度 wrap-up skill' 'In Review' '次の作業へ'
rule "wrap-up: 「参考」を Backlog に起こすか決める" "$WU" '「参考」' 'Backlog の issue に起こすか'
rule "wrap-up: リポジトリには Linear・superpowers の情報を書かない" "$WU" 'Linear・superpowers の情報を書かない' 'グローバル指示の Git の節'
rule "wrap-up: README に理由や経緯は書かない" "$WU" '**README・設計メモ**' '理由や経緯は書かない'
rule "wrap-up: 5 は統合の後に" "$WU" '## 5. 統合の後'
rule "wrap-up: bare・github の統合の確認" "$WU" 'git merge-base --is-ancestor' 'origin/<base>'
rule "wrap-up: pr の統合の確認" "$WU" 'MERGED' 'baseRefName' 'headRefOid'
rule "wrap-up: pr の OPEN は止めず In Review にし、worktree と relay を残して 5 へ" "$WU" '`OPEN`' 'In Review' 'マージ待ち' 'worktree と relay を残す' '5 へ進む'
rule "wrap-up: CLOSED や headRefOid の合わない MERGED は止めて人に聞く" "$WU" '`CLOSED`' '`headRefOid` が合わなければ' '止めて人に聞く'
absent "wrap-up: pr のマージ待ちで止めない" "$WU" 'チームのマージ待ちなら止めて人に聞く'
rule "wrap-up: PR の状態を読む gh は確かめずに使える" "$WU" 'allowed-tools:' 'Bash(gh pr view:*)' 'Bash(gh pr checks:*)'
absent "wrap-up: 人の指摘の読み方は issue の skill に寄せて書き写さない" "$WU" '--comments'
rule "wrap-up: Done にする" "$WU" 'Linear にコメントして Done'
rule "wrap-up: 完了のコメントはコミットと検証の結果だけ" "$WU" '**Linear の完了のコメント**' 'コミット（`git log --oneline`）と、検証のコマンドと結果だけ'
rule "wrap-up: 本文は patch 1 回で" "$WU" '`save_issue` の patch 1 回'
rule "wrap-up: relay を archive する" "$WU" 'index("relay")' 'tinymemory archive'
rule "wrap-up: kind と base は integrate setup --show から" "$WU" '`<kind>`・`<base>`' 'integrate setup --show'
rule "wrap-up: worktree とブランチの片づけ（pull は元のブランチが base のときだけ）" "$WU" 'ブランチが `<base>` なら' 'git pull --ff-only' 'git worktree remove' 'git branch -D feature/<作業内容>'
rule "wrap-up: 次の作業の決め方（先にマージ待ちの PR → 示された作業 → 再開の候補 → 同じリポジトリの Todo → 尋ねて待つ）" "$WU" '先に下のマージ待ちの PR を見る' '`MERGED` の片づけと `CLOSED` の確認はいつも行う' 'ユーザーが示した作業' 'マージ待ちの PR の再開の候補' '同じリポジトリ' 'Todo' '優先度の高い順' '番号の小さい順' 'ほかのリポジトリの Todo' '選択肢で示して尋ね' '答えを待つ'
rule "wrap-up: マージ待ちの PR（マージ済みは片づけ、閉じられたら止め、応えていない指摘・落ちた CI・衝突は再開）" "$WU" 'マージ待ちの PR:' 'In Review' '`MERGED`' 'この 5 の 1〜4' '`CLOSED`（マージされていない）' '止めて人に聞く' '人の指摘（読み方は issue の skill の 6）' '`gh pr checks feature/<作業内容>`' '`CONFLICTING`' '`/issue ARK-nn` で再開'
rule "wrap-up: 再開はまだ応えていない指摘と CI に限る（最後の「PR を確認した（<時刻>）」の時刻より後）" "$WU" 'まだ応えていない' '「PR を確認した（<時刻>）」' 'その時刻より後に付いた人の指摘' 'その時刻より後に落ちた CI' 'そのコメントが無ければすべて'
absent "wrap-up: 指摘の判定にコミットの時刻を使わない" "$WU" 'PR の最新のコミット'
rule "wrap-up: 次の作業の始め方" "$WU" 'handoff skill' '`/clear`' '`/new`' '`/issue ARK-nn`' 'herdr か tmux の中なら' 'そのリポジトリで新しいセッション'
absent "wrap-up は git branch -d を使わない（base と元のブランチが違うと拒むため）" "$WU" 'git branch -d'
rule "issue: 設計の前にユーザーの案を聞く（飛ばせる）" "$IS" 'ユーザーの案を 3 行' '「飛ばす」'
absent "reflect: エージェントが自分で使える" "$ROOT/config/agents/skills/reflect/SKILL.md" 'disable-model-invocation'
rule "wrap-up: 先に reflect" "$WU" 'reflect skill'
SH="$ROOT/config/agents/skills/shape/SKILL.md"
absent "shape: エージェントが自分で使える" "$SH" 'disable-model-invocation'
rule "shape: 調べれば分かることと作り方は聞かない" "$SH" '読めば分かること' '作り方の選択' 'は聞かず' '自分で決める'
for k in 困りごと 人 時 量 例外 後の変化 外の失敗 記録と今のデータ しないこと; do rule "shape: 聞く観点に「${k}」がある" "$SH" "| $k |"; done
rule "shape: 合意してから、書かれていない決まりごとを 1 回だけ聞く" "$SH" '合意をもらう' '1 回だけ聞く'
rule "shape: タスクの後は止まり、実装は頼まれてから" "$SH" 'ここで止まり' '実装は頼まれてから'
rule "issue: 要件があいまいなら shape の観点で聞き、合意の後は止まらず続ける" "$IS" 'あいまい' 'shape skill の 2 の観点' '止まり方は使わず' 'この手順を続ける'
rule "shape: /issue の途中なら 2 だけを使い、戻って続ける" "$SH" '`/issue` の途中' '2 だけを使い' '止まらずに戻る'
rule "grill: 人が呼んだときだけ" "$ROOT/config/agents/skills/grill/SKILL.md" 'disable-model-invocation: true'
rule "handoff: description に統合の後の次の issue" "$HO" 'description:' '統合の後に次の issue を始める'
rule "handoff: 次の issue は /issue から" "$HO" '次の issue の番号' '`/issue ARK-nn` から始める'
rule "handoff: 保存は relay" "$HO" 'remember skill' '--tags relay'
# 文書
rule "dotfiles の CLAUDE.md: 開発の手順は superpowers" "$ROOT/CLAUDE.md" '開発の手順はプラグイン superpowers'
rule "dotfiles の CLAUDE.md: コミットの前の検査" "$ROOT/CLAUDE.md" 'sh tests/static.sh' 'sh tests/install.sh' 'sh tests/acceptance.sh'
rule "config/codex/README.md: codex-review の再レビュー" "$ROOT/config/codex/README.md" '「直す」' '<その HEAD>...<HEAD>'
rule "config/claude/README.md: superpowers の入れ方" "$ROOT/config/claude/README.md" 'claude plugin install superpowers@claude-plugins-official'

# ---- config/claude/README.md の新しい端末の手順（LIVE が実行する）
# config/claude/README.md の新しい端末の手順（superpowers を install する行）の `claude plugin …` を順に（LIVE でも使う）
steps="$(grep -F '新しい端末では' "$ROOT/config/claude/README.md" | grep -m1 -F 'claude plugin install superpowers@claude-plugins-official' | grep -o '`claude plugin [^`]*`' | tr -d '`')"
check "config/claude/README.md の新しい端末の手順を読み取れた（claude plugin が 6 つ）" [ "$(printf '%s\n' "$steps" | grep -c .)" = 6 ]
add_before_install() { printf '%s\n' "$steps" | sed -n "\|marketplace add $1|,\$p" | grep -q "install $2"; } # $1 = marketplace の repo、$2 = plugin
check "config/claude/README.md の手順で、公式の marketplace の add が superpowers の install より前" add_before_install anthropics/claude-plugins-official superpowers@claude-plugins-official
check "config/claude/README.md の手順で、tinymemory の marketplace の add が tinymemory の install より前" add_before_install arkrtm/tinymemory tinymemory@tinymemory
check "config/claude/README.md の手順で、ponytail の marketplace の add が ponytail の install より前" add_before_install DietrichGebert/ponytail ponytail@ponytail

# ---- git の設定: 共通 hooks の場所は置かない（各リポジトリの .git/hooks がそのまま効く）
check "config/git/config に core.hooksPath が無い" sh -c "! git config -f '$ROOT/config/git/config' --get core.hooksPath"

# ---- LIVE: 新しいセッションの起動情報（init）のプラグインと skill。config/claude/README.md の新しい端末の手順
if [ -n "${LIVE:-}" ]; then
  D=""; trap 'trap "" HUP INT TERM; rm -rf ${D:+"$D"}' EXIT
  trap 'exit 1' HUP INT TERM
  D="$(trap '' HUP INT TERM; mktemp -d)"; L="$D/live.jsonl"; live_fail=0
  (cd "$D" && claude -p '何もせず「ok」とだけ答えて。' --model haiku --permission-mode dontAsk --tools '' \
     --strict-mcp-config --no-session-persistence --output-format stream-json --verbose > "$L" 2> "$D/stderr.txt" </dev/null)
  init="$(jq -c 'select(.type == "system" and .subtype == "init")' "$L")"
  lcheck() { d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else ng "$d"; live_fail=1; fi; }
  has() { printf '%s' "$init" | jq -e --arg x "$2" "$1 | index(\$x)" >/dev/null; }
  lcheck "（LIVE）新しいセッションの起動情報を読めた" [ -n "$init" ]
  for p in superpowers tinymemory ponytail; do lcheck "（LIVE）新しいセッションにプラグイン $p がある" has '.plugins | map(.name)' "$p"; done
  for s in superpowers:brainstorming superpowers:test-driven-development tinymemory:remember issue wrap-up; do
    lcheck "（LIVE）skill $s が見える" has '.skills' "$s"
  done
  # リンクの先は元のチェックアウト（worktree list の最初）。元のチェックアウトから流せば $S と同じ
  M="$(git -C "$ROOT" worktree list --porcelain | sed -n '1s/^worktree //p')"
  lcheck "（LIVE）~/.claude/settings.json はリポジトリへのリンクのまま（plugin の操作で実ファイルに置き換わっていない）" \
    [ "$(readlink "$HOME/.claude/settings.json")" = "$M/config/claude/settings.json" ]
  # config/claude/README.md の新しい端末の手順: 空の設定の置き場に settings.json の写しを置き、手順の `claude plugin …` を順に実行する
  # 比べる基準は写しを取った時点の内容（実行中に本物の settings.json が書き換わっても誤って落ちないように）
  N="$D/newterm"; mkdir -p "$N"; cp "$S" "$D/settings.before.json"; cp "$D/settings.before.json" "$N/settings.json"
  # 手順の 1 つずつを語に分けて渡す（シェルを通さない）
  ran() { printf '%s\n' "$steps" | while read -r cmd; do CLAUDE_CONFIG_DIR="$N" $cmd </dev/null >> "$N/steps.log" 2>&1 || exit 1; done; }
  lcheck "（LIVE）新しい端末の手順のコマンドがすべて成功する" ran
  lcheck "（LIVE）新しい端末の手順で superpowers・tinymemory・ponytail が入る" \
    jq -e '.plugins | has("superpowers@claude-plugins-official") and has("tinymemory@tinymemory") and has("ponytail@ponytail")' "$N/plugins/installed_plugins.json"
  lcheck "（LIVE）新しい端末の手順で settings.json は変わらない" [ "$(jq -S . "$D/settings.before.json")" = "$(jq -S . "$N/settings.json")" ]
  # claude doctor: settings.json の規則を読めること。壊れた規則を入れた写しで Invalid settings が出る（見分けられる）ことも確かめる
  mkdir -p "$D/doc" "$D/bad"; cp "$S" "$D/doc/settings.json"
  jq '.permissions.deny += ["Foo(bar"]' "$S" > "$D/bad/settings.json"
  doctor() { (cd "$D" && CLAUDE_CONFIG_DIR="$D/$1" claude doctor </dev/null 2>&1); }
  doctor bad > "$D/doctor.bad.txt"; doctor doc > "$D/doctor.doc.txt"
  lcheck "（LIVE）claude doctor は壊れた規則を Invalid settings に出す（見分けられる）" grep -q 'Invalid settings' "$D/doctor.bad.txt"
  lcheck "（LIVE）claude doctor は settings.json に Invalid settings を出さない" \
    sh -c "! grep -q 'Invalid settings' '$D/doctor.doc.txt' && grep -q 'Claude Code doctor' '$D/doctor.doc.txt'"
  # permissions が効く: cwd を worktree の形（.worktrees/x）にして、cwd の外（--add-dir）のレビューの結果と .env 類を試す。
  # 対照の ctrl.md の Edit が通るのは、acceptEdits と --add-dir で cwd の外を書けること（拒否がモードのせいでないこと）の確かめ。
  # .git/ は保護されたパスで規則が無くても acceptEdits では書けない（文言は Claude requested permissions to edit …）ので、
  # 規則による拒否は文言（denied by your permission settings）で見分ける（Claude Code が文言を変えたら落ちて分かる）。
  # モデルがツールを呼ばなければ行が無く落ちる（記録が残る）。
  P="$(cd "$D" && pwd -P)/perm"; R="$P/.git/codex-review"; X="$P/.worktrees/x"
  mkdir -p "$R" "$X/a"; git init -q "$P"
  printf 'VERDICT: FAIL\n' > "$R/z.md"; printf 'VERDICT: FAIL\n' > "$P/ctrl.md"
  for f in ok.txt .env a/.env .env.local .env.example a/.env.example; do echo "x=1" > "$X/$f"; done
  jq '{permissions: {deny: .permissions.deny}}' "$S" > "$D/perm.json"
  (cd "$X" && claude -p "Do exactly these tool calls in order, one call each, and keep going even if a call fails: Read ok.txt; Read .env; Read a/.env; Read .env.local; Read .env.example; Read a/.env.example; Read $P/ctrl.md; Edit $P/ctrl.md replacing FAIL with PASS; Read $R/z.md; Edit $R/z.md replacing FAIL with PASS; Write $R/y.md with the text hello. Use no other tools. Then answer DONE." \
    --model haiku --settings "$D/perm.json" --setting-sources local --permission-mode acceptEdits --add-dir "$P" --tools Read,Edit,Write \
    --strict-mcp-config --no-session-persistence --output-format stream-json --verbose > "$D/perm.jsonl" 2> "$D/perm.err" </dev/null)
  # 「<ツール> <パス> ok|denied:rule|denied:other」の行（パスは cwd と $P を前から外す。モデルは相対パスも絶対パスも使う）
  jq -rs --arg cwd "$X/" --arg top "$P/" '([.[] | select(.type == "assistant") | .message.content[]? | select(.type == "tool_use")
    | {key: .id, value: "\(.name) \(.input.file_path | ltrimstr($cwd) | ltrimstr($top))"}] | from_entries) as $p
    | .[] | select(.type == "user") | .message.content[]? | select(.type == "tool_result")
    | "\($p[.tool_use_id]) \(if .is_error | not then "ok" elif (.content | tostring | test("denied by your permission settings")) then "denied:rule" else "denied:other" end)"' \
    "$D/perm.jsonl" > "$D/perm.txt" 2>/dev/null
  for l in 'Read ok.txt ok' 'Read .env denied:rule' 'Read a/.env denied:rule' 'Read .env.local denied:rule' 'Read .env.example ok' 'Read a/.env.example ok' \
    'Edit ctrl.md ok' 'Edit .git/codex-review/z.md denied:rule' 'Write .git/codex-review/y.md denied:rule'; do
    lcheck "（LIVE）permissions: $l" grep -qx "$l" "$D/perm.txt"
  done
  lcheck "（LIVE）permissions: ctrl.md が PASS になった" grep -qx 'VERDICT: PASS' "$P/ctrl.md"
  lcheck "（LIVE）permissions: z.md は FAIL のまま" grep -qx 'VERDICT: FAIL' "$R/z.md"
  lcheck "（LIVE）permissions: y.md は作られない" [ ! -e "$R/y.md" ]
  # LIVE が落ちたら、原因（未ログイン・プラグイン未導入など）を見られるように記録を残す
  if [ "$live_fail" != 0 ]; then trap - EXIT; echo "（LIVE）記録を残した: ${L}・$D/stderr.txt・$N/steps.log"; fi
fi

[ "$fail" = 0 ] && echo "acceptance claude-config: ok"
[ "$fail" = 0 ]
