-- コードを読み、エージェントの変更をレビューするための構成。キーの一覧は <leader>（スペース）を押して待つ

vim.g.mapleader = " "

local o = vim.opt
o.number = true
o.cursorline = true
o.signcolumn = "yes"
o.scrolloff = 5
o.ignorecase = true
o.smartcase = true
o.termguicolors = true
o.undofile = true
o.clipboard = "unnamedplus"

-- SSH 越しは OSC52 でローカルのクリップボードへコピー（貼り付けは端末側で行う）
if vim.env.SSH_TTY then
  local osc52 = require("vim.ui.clipboard.osc52")
  local function paste()
    return { vim.fn.split(vim.fn.getreg(""), "\n"), vim.fn.getregtype("") }
  end
  vim.g.clipboard = {
    name = "OSC 52",
    copy = { ["+"] = osc52.copy("+"), ["*"] = osc52.copy("*") },
    paste = { ["+"] = paste, ["*"] = paste },
  }
end

-- treesitter のパーサーがある言語は treesitter でハイライト（無ければ従来のハイライト）
vim.api.nvim_create_autocmd("FileType", {
  callback = function(args)
    pcall(vim.treesitter.start, args.buf)
  end,
})

-- 外部（エージェント）の変更は 'autoread'（0.13 から監視して即座に）で読み直す。変更前には u で戻れる

-- ===== LSP =====
-- PATH にあるものだけ使う（ty・ruff は mise で入る。ほかはプロジェクトや端末で入れた版）。設定は nvim-lspconfig。
-- キーは組み込み: grd 定義 / grr 参照 / gri 実装 / grt 型 / grn 改名 / gra 修正 / gO 目次 / K 説明 / ]d 次の診断
vim.diagnostic.config({ virtual_text = true, severity_sort = true })
vim.api.nvim_create_autocmd("LspAttach", {
  callback = function(args)
    vim.keymap.set("n", "grd", vim.lsp.buf.definition, { buffer = args.buf, desc = "定義へ" })
    local client = vim.lsp.get_client_by_id(args.data.client_id)
    if client and client:supports_method("textDocument/completion") then
      vim.lsp.completion.enable(true, client.id, args.buf, { autotrigger = true })
    end
  end,
})

require("agent").setup()

-- ===== プラグイン（lazy.nvim）=====
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not vim.uv.fs_stat(lazypath) then
  vim.fn.system({ "git", "clone", "--filter=blob:none", "--branch=stable", "https://github.com/folke/lazy.nvim.git", lazypath })
  -- lazy.nvim 自身も lazy-lock.json のコミットに揃える（端末ごとにずれて lock に差分が出るのを防ぐ）
  local ok, lock = pcall(function()
    return vim.json.decode(table.concat(vim.fn.readfile(vim.fn.stdpath("config") .. "/lazy-lock.json"), "\n"))
  end)
  if ok and lock["lazy.nvim"] then
    vim.fn.system({ "git", "-C", lazypath, "checkout", "-q", lock["lazy.nvim"].commit })
  end
end
vim.opt.rtp:prepend(lazypath)

require("lazy").setup({
  {
    "navarasu/onedark.nvim",
    priority = 1000,
    config = function()
      require("onedark").load()
    end,
  },

  {
    "nvim-lualine/lualine.nvim",
    dependencies = { "nvim-tree/nvim-web-devicons" },
    opts = {
      options = {
        theme = "onedark",
        globalstatus = true, -- 分割時もステータスラインは 1 本
        component_separators = "",
        section_separators = "",
      },
      sections = {
        lualine_a = { "mode" },
        lualine_b = {
          "branch",
          {
            "diff",
            source = function()
              local g = vim.b.gitsigns_status_dict
              return g and { added = g.added, modified = g.changed, removed = g.removed }
            end,
          },
        },
        lualine_c = { { "filename", path = 1 } },
        lualine_x = { "diagnostics", "filetype" },
        lualine_y = {},
        lualine_z = { "location" },
      },
    },
  },

  {
    "neovim/nvim-lspconfig",
    lazy = false,
    config = function()
      for name, bin in pairs({
        ty = "ty", ruff = "ruff", rust_analyzer = "rust-analyzer", gopls = "gopls",
        ts_ls = "typescript-language-server", lua_ls = "lua-language-server",
      }) do
        if vim.fn.executable(bin) == 1 then vim.lsp.enable(name) end
      end
    end,
  },

  {
    "ibhagwan/fzf-lua",
    cmd = "FzfLua",
    init = function()
      -- 選択の画面（送り先・コードの修正など）も fzf にする。最初に呼ばれたときに読み込む
      vim.ui.select = function(...)
        require("fzf-lua").register_ui_select()
        vim.ui.select(...)
      end
    end,
    opts = {},
    keys = {
      { "<leader>ff", "<cmd>FzfLua files<cr>", desc = "ファイル検索" },
      { "<leader>fg", "<cmd>FzfLua live_grep<cr>", desc = "全文検索" },
      { "<leader>fw", "<cmd>FzfLua grep_cword<cr>", desc = "カーソルの語を検索" },
      { "<leader>fw", "<cmd>FzfLua grep_visual<cr>", mode = "x", desc = "選択範囲を検索" },
      { "<leader>fb", "<cmd>FzfLua buffers<cr>", desc = "バッファ一覧" },
      { "<leader>fr", "<cmd>FzfLua oldfiles<cr>", desc = "最近開いたファイル" },
      { "<leader>fs", "<cmd>FzfLua lsp_live_workspace_symbols<cr>", desc = "シンボル検索" },
      { "<leader>f.", "<cmd>FzfLua resume<cr>", desc = "前の検索を再開" },
    },
  },

  -- 変更のレビュー。画面の中で g? がキーの一覧、- でステージ、q で閉じる
  {
    "dlyongemallo/diffview-plus.nvim",
    cmd = { "DiffviewOpen", "DiffviewFileHistory" },
    opts = function()
      local close = { { "n", "q", "<cmd>DiffviewClose<cr>", { desc = "閉じる" } } }
      return { enhanced_diff_hl = true, keymaps = { view = close, file_panel = close, file_history_panel = close } }
    end,
    keys = {
      { "<leader>gd", "<cmd>DiffviewOpen<cr>", desc = "まだコミットしていない変更" },
      { "<leader>gb", function()
        -- 統合先は integrate setup の設定、無ければリモートの既定のブランチ
        local ok, p = pcall(vim.system, { "integrate", "setup", "--show" }, { text = true })
        local base = ok and p:wait().stdout:match("base=(%S+)") or "HEAD"
        vim.cmd(("DiffviewOpen origin/%s...HEAD --imply-local"):format(base))
      end, desc = "ブランチ全体の変更" },
      { "<leader>gh", "<cmd>DiffviewFileHistory %<cr>", desc = "このファイルの履歴" },
      { "<leader>gh", ":DiffviewFileHistory<cr>", mode = "x", desc = "選択範囲の履歴" },
    },
  },

  -- <leader> などを押して待つと、続きのキーを出す
  {
    "folke/which-key.nvim",
    event = "VeryLazy",
    opts = { spec = {
      { "<leader>a", group = "エージェント" },
      { "<leader>f", group = "探す" },
      { "<leader>g", group = "変更・履歴" },
      { "<leader>h", group = "変更のかたまり" },
    } },
  },

  {
    "lewis6991/gitsigns.nvim",
    event = { "BufReadPre", "BufNewFile" },
    opts = {
      on_attach = function(buf)
        local gs = require("gitsigns")
        local map = function(lhs, rhs, desc)
          vim.keymap.set("n", lhs, rhs, { buffer = buf, desc = desc })
        end
        -- diff モード（<leader>hd、nvim -d）では組み込みの ]c [c（差分間の移動）をそのまま使う（gitsigns の README の推奨）
        map("]c", function() if vim.wo.diff then vim.cmd.normal({ "]c", bang = true }) else gs.nav_hunk("next") end end, "次の変更")
        map("[c", function() if vim.wo.diff then vim.cmd.normal({ "[c", bang = true }) else gs.nav_hunk("prev") end end, "前の変更")
        map("<leader>hp", gs.preview_hunk, "変更内容を表示")
        map("<leader>hb", function() gs.blame_line({ full = true }) end, "この行の blame")
        map("<leader>hd", gs.diffthis, "ファイル全体の diff")
        map("<leader>hs", gs.stage_hunk, "ステージする（もう一度で戻す）")
        map("<leader>hr", gs.reset_hunk, "変更を捨てる")
      end,
    },
  },

  {
    "mikavilpas/yazi.nvim",
    dependencies = { "nvim-lua/plenary.nvim" },
    event = "VeryLazy",
    -- ディレクトリは yazi で開くので netrw は読まない（yazi.nvim の README の推奨。VeryLazy より先に netrw が読まれるのを防ぐ）
    init = function() vim.g.loaded_netrwPlugin = 1 end,
    keys = {
      { "<leader>e", "<cmd>Yazi<cr>", desc = "yazi（現在のファイルの場所）" },
      { "<leader>E", "<cmd>Yazi cwd<cr>", desc = "yazi（作業ディレクトリ）" },
    },
    opts = { open_for_directories = true },
  },

  -- コマンドライン・メッセージ・通知の UI を置き換える（通知は noice 自身の表示。nvim-notify は入れない）
  {
    "folke/noice.nvim",
    event = "VeryLazy",
    dependencies = { "MunifTanjim/nui.nvim" },
    opts = {
      presets = {
        bottom_search = true, -- / と ? の検索は従来どおり画面下に出す
        command_palette = true, -- : のコマンドラインと補完候補を画面上部にまとめて出す
        long_message_to_split = true, -- 長いメッセージは分割ウィンドウに出す
      },
    },
  },

  -- パーサーのビルドに C コンパイラと tree-sitter CLI（mise）が必要。使えない端末では読み込まない
  -- （tree-sitter の配布バイナリは glibc 2.39 以上が必要で、Debian 12 では起動しない）
  {
    "nvim-treesitter/nvim-treesitter",
    branch = "main",
    lazy = false,
    build = ":TSUpdate",
    cond = vim.fn.executable("cc") == 1
      and vim.fn.executable("tree-sitter") == 1
      and vim.system({ "tree-sitter", "--version" }):wait().code == 0,
    config = function()
      require("nvim-treesitter").install({
        "bash", "css", "dockerfile", "go", "html", "javascript", "json", "lua",
        "markdown", "markdown_inline", "python", "regex", "rust", "sql", "toml", "tsx",
        "typescript", "yaml",
      })
    end,
  },
}, {
  install = { colorscheme = { "onedark" } },
  change_detection = { notify = false },
  rocks = { enabled = false },
})
