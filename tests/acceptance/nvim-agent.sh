#!/bin/sh
# Neovim からエージェントへの送信（config/nvim/lua/agent.lua）: 偽の herdr で、書いた指摘がずれた行に追従し、
# 同じリポジトリのエージェントに場所付きでまとめて届き、送った後に消えること。送れなければ残ること
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
NVIM="$(mise which nvim 2>/dev/null || command -v nvim)" || { echo "省いた Neovim からの送信（nvim が無い）"; exit 0; }
T=""; trap 'trap "" HUP INT TERM; rm -rf ${T:+"$T"}' EXIT
trap 'exit 1' HUP INT TERM
T="$(trap '' HUP INT TERM; mktemp -d)"; T="$(cd "$T" && pwd -P)"
mkdir -p "$T/bin" "$T/repo/.git" "$T/other/.git"
printf 'a\nb\nc\nd\n' > "$T/repo/x.py"
cat > "$T/bin/herdr" <<SH
#!/bin/sh
case "\$1 \$2" in
  "agent list") echo '{"result":{"agents":[{"pane_id":"p1","agent":"pi","cwd":"$T/other","agent_status":"idle"},{"pane_id":"p2","agent":"claude","cwd":"$T/repo","agent_status":"idle"},{"pane_id":"me","agent":"pi","cwd":"$T/repo","agent_status":"idle"}]}}' ;;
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
  agent.submit(); assert(sent() == nil, "送った後に指摘が残っている")
  vim.api.nvim_win_set_cursor(0, { 1, 0 }); say = "これは何？"; agent.ask()
  s = sent(); assert(s == "p2|x.py:1 これは何？", "聞く: " .. tostring(s))
end)
if not ok then io.stderr:write(tostring(err) .. "\n") end
vim.cmd(ok and "qall!" or "cquit 1")
LUA
if out="$(cd "$T/repo" && env -u TMUX HOME="$T" XDG_STATE_HOME="$T/state" T="$T" HERDR_ENV=1 HERDR_PANE_ID=me PATH="$T/bin:$PATH" \
  "$NVIM" --clean --headless --cmd "set rtp^=$ROOT/config/nvim" -l "$T/t.lua" 2>&1)"; then echo "acceptance nvim-agent: ok"
else echo "FAIL Neovim からの送信: $out"; exit 1; fi
