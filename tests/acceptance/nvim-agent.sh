#!/bin/sh
# Neovim からエージェントへの送信（config/nvim/lua/agent.lua）: 偽の herdr で、書いた指摘がずれた行に追従し、
# 同じリポジトリのエージェントに場所付きでまとめて届き、送った後に消えること。送れなければ残ること
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
NVIM="$(mise which nvim 2>/dev/null || command -v nvim)" || { echo "省いた Neovim からの送信（nvim が無い）"; exit 0; }
JQ="$(mise which jq 2>/dev/null || command -v jq)" || { echo "FAIL jq が無い（mise で入る）"; exit 1; }
T=""; trap 'trap "" HUP INT TERM; [ -z "$T" ] || env -u TMUX TMUX_TMPDIR="$T" tmux kill-server 2>/dev/null || true; rm -rf ${T:+"$T"}' EXIT
trap 'exit 1' HUP INT TERM
T="$(trap '' HUP INT TERM; mktemp -d)"; T="$(cd "$T" && pwd -P)"
mkdir -p "$T/bin"; for r in repo other; do git init -q "$T/$r"; done
git -C "$T/repo" -c user.name=x -c user.email=x@x commit -q --allow-empty -m x; git -C "$T/repo" worktree add -q "$T/repo/.worktrees/w"
printf 'a\nb\nc\nd\n' > "$T/repo/x.py"
cat > "$T/bin/herdr" <<SH
#!/bin/sh
case "\$1 \$2" in
  "agent list") [ -e "$T/parent" ] && echo '{"result":{"agents":[{"pane_id":"p4","agent":"claude","cwd":"$T","agent_status":"idle"}]}}' && exit
    [ -e "$T/sibling" ] && echo '{"result":{"agents":[{"pane_id":"p3","agent":"pi","cwd":"$T/repo/.worktrees/w","agent_status":"idle"}]}}' && exit
    [ -e "$T/away" ] && echo '{"result":{"agents":[{"pane_id":"p1","name":null,"agent":"pi","foreground_cwd":null,"cwd":"$T/other","agent_status":"idle"}]}}' && exit; echo '{"result":{"agents":[{"pane_id":"p1","agent":"pi","cwd":"$T/other","agent_status":"idle"},{"pane_id":"p2","agent":"claude","cwd":"$T/repo","agent_status":"idle"},{"pane_id":"me","agent":"pi","cwd":"$T/repo","agent_status":"idle"}]}}' ;;
  "agent prompt") [ -e "$T/refuse" ] && exit 1; printf '%s|%s' "\$3" "\$4" > "$T/sent" ;;
esac
SH
chmod +x "$T/bin/herdr"
cat > "$T/t.lua" <<'LUA'
local T = vim.env.T
local ok, err = pcall(function()
  vim.notify = function() end
  local agent = require("agent"); agent.setup()
  local say; vim.ui.input = function(_, cb) cb(say) end
  local function note(line, text) vim.api.nvim_win_set_cursor(0, { line, 0 }); say = text; agent.note() end
  local function sent() local f = io.open(T .. "/sent"); if not f then return nil end; local s = f:read("a"); f:close(); os.remove(T .. "/sent"); return s end
  vim.cmd.edit(T .. "/repo/x.py")
  note(2, "消す指摘"); note(2, "") -- 空で消える
  note(3, "直す指摘"); note(3, "理由は？") -- 同じ行は書き直す
  vim.fn.writefile({ "new", "a", "b", "c", "d" }, T .. "/repo/x.py") -- エージェントが上に 1 行足した
  vim.cmd("checktime"); vim.cmd("edit")
  vim.fn.writefile({}, T .. "/refuse"); agent.submit()
  assert(sent() == nil, "断られたのに送った")
  os.remove(T .. "/refuse"); agent.submit()
  local s = sent()
  assert(s and s:find("^p2|") and s:find("1. x.py:4 `c`\n   理由は？", 1, true) and not s:find("2. ", 1, true), "送った中身: " .. tostring(s))
  -- Neovim の中の編集でずれても追う（近くに同じ行があっても、書いた行を追う）
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "x", "}", "y", "}" })
  note(2, "閉じ"); vim.api.nvim_buf_set_lines(0, 0, 0, false, { "1", "2" })
  note(4, "閉じ 2"); agent.submit(); s = sent()
  assert(s and s:find("1. x.py:4 `}`\n   閉じ 2", 1, true) and not s:find("2. ", 1, true), "編集の後: " .. tostring(s))
  agent.submit(); assert(sent() == nil, "送った後に指摘が残っている")
  vim.api.nvim_win_set_cursor(0, { 1, 0 }); say = "これは何？"; agent.ask()
  s = sent(); assert(s == "p2|x.py:1 これは何？", "聞く: " .. tostring(s))
  -- worktree から: 元のチェックアウトのエージェントに、そこから見た場所で送る。レビュー画面の古い版も
  vim.cmd.cd(T .. "/repo/.worktrees/w"); vim.cmd.edit("y.py"); agent.ask()
  s = sent(); assert(s == "p2|.worktrees/w/y.py:1 これは何？", "worktree: " .. tostring(s))
  vim.cmd("enew"); vim.api.nvim_buf_set_name(0, "diffview://" .. T .. "/repo/.git/worktrees/w/abc123/src/a.py"); agent.ask()
  s = sent(); assert(s == "p2|.worktrees/w/src/a.py:1 (abc123) これは何？", "worktree の古い版: " .. tostring(s))
  -- 片づけた worktree の画面が残っていても、送れる
  vim.cmd("enew"); vim.api.nvim_buf_set_name(0, "diffview://" .. T .. "/repo/.git/worktrees/gone/abc123/src/a.py")
  vim.cmd.edit("y.py"); note(1, "残る画面"); agent.submit(); assert(sent(), "片づけた worktree の画面で止まった")
  -- 別の worktree や別のリポジトリにしかいなければ、1 つだけでも確かめてから送る
  local asked = 0; vim.ui.select = function(l, _, cb) asked = asked + 1; cb(nil) end
  vim.fn.writefile({}, T .. "/away"); agent.ask()
  assert(asked == 1 and sent() == nil, "別のリポジトリに黙って送った")
  vim.cmd.cd(T .. "/repo"); os.remove(T .. "/away"); vim.fn.writefile({}, T .. "/sibling"); agent.ask()
  assert(asked == 2 and sent() == nil, "別の worktree に黙って送った")
  vim.fn.mkdir(T .. "/notes"); vim.cmd.cd(T .. "/notes"); vim.fn.writefile({}, T .. "/parent"); agent.ask()
  assert(asked == 3 and sent() == nil, "git の外から、親ディレクトリのエージェントに黙って送った")
end)
if not ok then io.stderr:write(tostring(err) .. "\n") end
vim.cmd(ok and "qall!" or "cquit 1")
LUA
if out="$(cd "$T/repo" && env -u TMUX HOME="$T" XDG_STATE_HOME="$T/state" T="$T" HERDR_ENV=1 HERDR_PANE_ID=me PATH="$T/bin:$PATH" \
  "$NVIM" --clean --headless --cmd "set rtp^=$ROOT/config/nvim" -l "$T/t.lua" 2>&1)"; then :
else echo "FAIL Neovim からの送信: $out"; exit 1; fi

# tmux: 本物の tmux で、エージェントの pane がコピーモードでも届く
TMUXBIN="$(mise which tmux 2>/dev/null || command -v tmux)" || { echo "省いた Neovim から tmux への送信（tmux が無い）"; echo "acceptance nvim-agent: ok"; exit 0; }
PATH="$(dirname "$TMUXBIN"):$PATH"; export TMUX_TMPDIR="$T"; unset TMUX TMUX_PANE
# pane のコマンドの名前で見分けるので、行を写すだけの実行ファイル（jq）を claude という名前で動かす
cp "$JQ" "$T/bin/claude"
tmux -f /dev/null new-session -d -c "$T/repo" "exec $T/bin/claude --unbuffered -Rr . > $T/typed"; tmux copy-mode
cat > "$T/m.lua" <<'LUA'
vim.notify = function() end
vim.cmd.edit("x.py"); vim.ui.input = function(_, cb) cb("届くか") end
require("agent").ask(); vim.cmd("qall!")
LUA
(cd "$T/repo" && env -u HERDR_ENV TMUX="$(tmux display -p '#{socket_path}'),1,0" HOME="$T" XDG_STATE_HOME="$T/state" \
  "$NVIM" --clean --headless --cmd "set rtp^=$ROOT/config/nvim" -l "$T/m.lua") >"$T/out" 2>&1
i=0; while [ ! -s "$T/typed" ] && [ "$i" -lt 30 ]; do sleep 0.1; i=$((i + 1)); done
if [ "$(cat "$T/typed" 2>/dev/null)" = "x.py:1 届くか" ]; then echo "acceptance nvim-agent: ok"
else echo "FAIL Neovim から tmux への送信: $(cat "$T/typed" "$T/out" 2>/dev/null)"; exit 1; fi
