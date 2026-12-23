-- 隣の pane のエージェント（herdr・tmux の Claude Code / pi / Codex）に、見ている場所と質問・レビューの指摘を送る
local M = {}

local ns = vim.api.nvim_create_namespace("agent-review")
local KINDS = { claude = true, codex = true, pi = true }
local notes = {} -- { path, rev, first, last, code, text, buf, mark }
local chosen ---@type string? 前に選んだ pane

local function run(cmd, stdin)
  local ok, p = pcall(vim.system, cmd, { text = true, stdin = stdin })
  if not ok then return nil end
  local r = p:wait(5000)
  return r.code == 0 and (r.stdout or "") or nil
end

local function root(dir) return vim.fs.root(dir, ".git") or dir end

--- 同じリポジトリかを比べる印（worktree はどれも同じになる）
local function repo(dir)
  local out = run({ "git", "-C", dir, "rev-parse", "--path-format=absolute", "--git-common-dir" })
  return out and vim.trim(out) or dir
end

--- 今のバッファのパスと、レビュー画面の古い版ならその版
local function current()
  local name = vim.api.nvim_buf_get_name(0)
  local top, rev, rel = name:match("^diffview://(.-)/%.git/([^/]+)/(.+)$")
  if rev == "worktrees" then -- <元>/.git/worktrees/<名前>/<版>/<パス>。worktree の場所は gitdir に書いてある
    local tree
    tree, rev, rel = rel:match("^([^/]+)/([^/]+)/(.+)$")
    local ok, link = pcall(vim.fn.readfile, ("%s/.git/worktrees/%s/gitdir"):format(top, tree))
    if not ok then return name, nil end -- 片づけた worktree の画面が残っている
    top = vim.fs.dirname(vim.trim(link[1]))
  end
  if top then return vim.fs.joinpath(top, rel), rev end
  return vim.fs.normalize(name), nil
end

--- 送り先を herdr か tmux から集める: 同じ worktree、元のチェックアウト、同じリポジトリ、ほかの全部の順に、いる所まで。
--- 後の 2 つは別の作業のエージェントかもしれないので、確かめるときの見出しも返す
local function targets()
  local found = {}
  if vim.env.HERDR_ENV == "1" then
    local ok, res = pcall(vim.json.decode, run({ "herdr", "agent", "list" }) or "", { luanil = { object = true } })
    for _, a in ipairs(ok and res.result.agents or {}) do
      if a.pane_id ~= vim.env.HERDR_PANE_ID then
        found[#found + 1] = { mux = "herdr", pane = a.pane_id, name = a.name or a.agent or "agent", cwd = a.foreground_cwd or a.cwd or "", status = a.agent_status }
      end
    end
  elseif vim.env.TMUX then
    local out = run({ "tmux", "list-panes", "-a", "-F", "#{pane_id}\t#{pane_current_command}\t#{pane_current_path}" }) or ""
    for pane, cmd, cwd in out:gmatch("([^\t\n]+)\t([^\t\n]*)\t([^\n]*)") do
      if cmd:match("^%d+%.%d+%.%d+$") then cmd = "claude" end -- mac の Claude Code は版の番号で見える
      if KINDS[cmd] then found[#found + 1] = { mux = "tmux", pane = pane, name = cmd, cwd = cwd, status = "" } end
    end
  end
  local cwd = vim.fn.getcwd()
  local common = repo(cwd)
  local main = vim.fs.basename(common) == ".git" and vim.fs.dirname(common) or nil -- 元のチェックアウト（git の外には無い）
  for _, s in ipairs({ { root, root(cwd) }, { root, main }, { repo, common, "送り先（別の worktree で作業中）" } }) do
    local same = vim.tbl_filter(function(t) return t.cwd ~= "" and s[1](t.cwd) == s[2] end, found)
    if #same > 0 then return same, s[3] end
  end
  return found, "送り先（このリポジトリにはいない）"
end

local function pick(cb)
  local list, confirm = targets()
  if #list == 0 then return vim.notify("エージェントが見つからない（herdr か tmux の中で、別の pane で起動する）", vim.log.levels.WARN) end
  if #list == 1 and not confirm then return cb(list[1]) end
  table.sort(list, function(a, b) return a.pane == chosen and b.pane ~= chosen end) -- 前に選んだものを先頭に
  vim.ui.select(list, {
    prompt = confirm or "送り先",
    format_item = function(t) return ("%s  %s  %s %s"):format(t.name, t.pane, vim.fn.fnamemodify(t.cwd, ":~"), t.status) end,
  }, function(t)
    if t then chosen = t.pane; cb(t) end
  end)
end

local function send(t, text)
  local ok
  if t.mux == "herdr" then
    ok = run({ "herdr", "agent", "prompt", t.pane, text })
  else
    run({ "tmux", "copy-mode", "-q", "-t", t.pane }) -- 遡って読んでいると、Enter がコピーモードに取られる
    ok = run({ "tmux", "load-buffer", "-b", "nvim-agent", "-" }, text)
      and run({ "tmux", "paste-buffer", "-p", "-d", "-b", "nvim-agent", "-t", t.pane })
    if ok then vim.wait(200); ok = run({ "tmux", "send-keys", "-t", t.pane, "Enter" }) end
  end
  vim.notify(ok and ("%s に送った"):format(t.name) or ("%s に送れない（承認待ちなら先に答える）"):format(t.name), ok and vim.log.levels.INFO or vim.log.levels.ERROR)
  return ok ~= nil and ok ~= false
end

--- 今の行、または選択範囲
local function range()
  local a, b = vim.fn.line("."), vim.fn.line(".")
  if vim.fn.mode():match("^[vV\22]") then
    b = vim.fn.line("v")
    vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
  end
  return math.min(a, b), math.max(a, b)
end

local function ref(path, rev, first, last, cwd)
  local p = cwd and vim.fs.relpath(root(cwd), path) or path
  return ("%s:%d%s%s"):format(p or path, first, last > first and "-" .. last or "", rev and (" (%s)"):format(rev) or "")
end

--- 場所を付けて質問や指示を 1 つ送る
function M.ask()
  local path, rev = current()
  local first, last = range()
  vim.ui.input({ prompt = "エージェントへ: " }, function(text)
    if not text or text == "" then return end
    pick(function(t) send(t, ref(path, rev, first, last, t.cwd) .. " " .. text) end)
  end)
end

--- 場所をクリップボードに写す（別の端末・モバイルのエージェントに貼る）
function M.yank()
  local path, rev = current()
  local first, last = range()
  local r = ref(path, rev, first, last, vim.fn.getcwd())
  vim.fn.setreg("+", r)
  vim.notify(r)
end

-- ===== レビュー: 指摘を溜めて、まとめて送る =====

--- エージェントの編集で行がずれても、指摘した行の中身で今の位置を探す。もう無ければ nil
local function locate(note, lines)
  for d = 0, #lines do
    for _, i in ipairs({ note.first - d, note.first + d }) do
      if lines[i] == note.code then return i end
    end
  end
end

local function draw(buf)
  if not vim.api.nvim_buf_is_loaded(buf) then return end
  -- Neovim の中の編集でずれた分は extmark が追っているので、消す前に読む
  for _, n in ipairs(notes) do
    local pos = n.buf == buf and n.mark and vim.api.nvim_buf_get_extmark_by_id(buf, ns, n.mark, {})[1]
    if pos then n.last, n.first = pos + 1 + n.last - n.first, pos + 1 end
  end
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local path, rev = vim.api.nvim_buf_call(buf, current)
  local lines
  for _, n in ipairs(notes) do
    if n.path == path and n.rev == rev then
      lines = lines or vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      local at = locate(n, lines)
      if at then
        n.last, n.first = at + n.last - n.first, at
        n.buf, n.mark = buf, vim.api.nvim_buf_set_extmark(buf, ns, at - 1, 0, { virt_text = { { "  ▎" .. n.text, "DiagnosticInfo" } } })
      end
    end
  end
end

--- 指摘の位置を今の中身に合わせて描き直す。位置を使う前にも呼ぶ
local function redraw()
  for _, b in ipairs(vim.api.nvim_list_bufs()) do draw(b) end
end

--- 今の行（選択範囲）に指摘を書く。同じ行にあれば直す。空にすると消す
function M.note()
  redraw()
  local path, rev = current()
  local first, last = range()
  local code = vim.api.nvim_buf_get_lines(0, first - 1, first, false)[1] or ""
  local at
  for i, n in ipairs(notes) do
    if n.path == path and n.rev == rev and n.first == first then at = i end
  end
  vim.ui.input({ prompt = "指摘: ", default = at and notes[at].text or "" }, function(text)
    if not text then return end
    if at then table.remove(notes, at) end
    if text ~= "" then notes[#notes + 1] = { path = path, rev = rev, first = first, last = last, code = code, text = text } end
    redraw()
  end)
end

function M.render(list, cwd)
  local out = { "レビューの指摘。それぞれ、直すか、直さない理由を答えてください。", "" }
  for i, n in ipairs(list) do
    out[#out + 1] = ("%d. %s `%s`"):format(i, ref(n.path, n.rev, n.first, n.last, cwd), vim.trim(n.code))
    out[#out + 1] = "   " .. n.text
  end
  return table.concat(out, "\n")
end

function M.submit()
  if #notes == 0 then return vim.notify("指摘が無い（<leader>an で書く）") end
  redraw()
  pick(function(t)
    if send(t, M.render(notes, t.cwd)) then notes = {}; redraw() end
  end)
end

--- 指摘の一覧を quickfix に出す
function M.list()
  redraw()
  vim.fn.setqflist({}, " ", {
    title = "レビューの指摘",
    items = vim.tbl_map(function(n) return { filename = n.path, lnum = n.first, end_lnum = n.last, text = n.text } end, notes),
  })
  vim.cmd("botright copen")
end

function M.setup()
  vim.api.nvim_create_autocmd({ "BufWinEnter", "FileChangedShellPost" }, { callback = function(a) draw(a.buf) end })
  local map = function(mode, lhs, fn, desc) vim.keymap.set(mode, lhs, fn, { desc = desc }) end
  map({ "n", "x" }, "<leader>aa", M.ask, "場所を付けて聞く・頼む")
  map({ "n", "x" }, "<leader>an", M.note, "指摘を書く（空で消す）")
  map("n", "<leader>al", M.list, "指摘の一覧")
  map("n", "<leader>as", M.submit, "指摘をまとめて送る")
  map({ "n", "x" }, "<leader>ay", M.yank, "場所をコピー")
end

return M
