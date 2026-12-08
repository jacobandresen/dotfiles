return {
  -- tmux/nvim split navigation. Mapped via `keys` so LazyVim's own
  -- <C-h/j/k/l> window maps step aside (they'd otherwise override these).
  {
    "alexghergh/nvim-tmux-navigation",
    opts = { disable_when_zoomed = true },
    keys = {
      { "<C-h>", "<cmd>NvimTmuxNavigateLeft<cr>", desc = "Go to Left Window/Pane" },
      { "<C-j>", "<cmd>NvimTmuxNavigateDown<cr>", desc = "Go to Lower Window/Pane" },
      { "<C-k>", "<cmd>NvimTmuxNavigateUp<cr>", desc = "Go to Upper Window/Pane" },
      { "<C-l>", "<cmd>NvimTmuxNavigateRight<cr>", desc = "Go to Right Window/Pane" },
    },
  },

  -- formatters; LazyVim owns conform's config and format-on-save, so only opts here
  {
    "stevearc/conform.nvim",
    opts = function(_, opts)
      -- lua (stylua) and sh (shfmt) are already set by LazyVim
      opts.formatters_by_ft = vim.tbl_extend("force", opts.formatters_by_ft or {}, {
        json = { "jq" },
        rust = { "rustfmt" },
        cpp = { "clang-format" },
        c = { "clang-format" },
        cs = { "csharpier" },
        python = { "ruff_organize_imports", "ruff_format" },
        go = { "goimports" }, -- goimports also does gofmt's formatting
      })
      for _, ft in ipairs({
        "javascript", "typescript", "javascriptreact", "typescriptreact",
        "jsonc", "yaml", "markdown", "html", "css",
      }) do
        opts.formatters_by_ft[ft] = { "prettier" }
      end
    end,
  },

  -- ensure parsers for every language we debug/edit are installed
  {
    "nvim-treesitter/nvim-treesitter",
    opts = function(_, opts)
      opts.ensure_installed = opts.ensure_installed or {}
      vim.list_extend(opts.ensure_installed, {
        "c_sharp", "rust", "java", "javascript", "typescript", "tsx",
      })
    end,
  },

  -- database support (util.sidebars closes sibling sidebars automatically on FileType/BufWinEnter)
  {
    "kristijanhusak/vim-dadbod-ui",
    dependencies = {
      { "tpope/vim-dadbod", cmd = "DB" },
      { "kristijanhusak/vim-dadbod-completion", ft = { "sql", "mysql", "plsql" } },
    },
    cmd = { "DBUI", "DBUIToggle", "DBUIClose" },
    keys = {
      { "<leader>Du", "<cmd>DBUIToggle<cr>", desc = "DB Toggle UI" },
      { "<leader>De", function() require("util.db").execute("%") end, desc = "DB Execute Query" },
      { "<leader>De", function() require("util.db").execute("'<,'>") end, mode = "x", desc = "DB Execute Selection" },
    },
    init = function()
      vim.g.db_ui_use_nerd_fonts = 1
      vim.g.db_ui_save_location = vim.fn.stdpath("data") .. "/db_ui"
      vim.g.db_ui_show_help = 0
      -- Saving is separate from executing; avoid accidental duplicate writes.
      vim.g.db_ui_execute_on_save = 0
      vim.api.nvim_create_autocmd("FileType", {
        group = vim.api.nvim_create_augroup("dbui_keys", { clear = true }),
        pattern = "dbui",
        callback = function(args)
          vim.keymap.set("n", "<Esc>", "<cmd>DBUIClose<cr>", {
            buffer = args.buf,
            desc = "Close Database UI",
          })
        end,
      })
    end,
  },

  -- register dadbod as a blink.cmp source for sql filetypes
  {
    "saghen/blink.cmp",
    opts = {
      sources = {
        providers = {
          dadbod = {
            name = "Dadbod",
            module = "vim_dadbod_completion.blink",
          },
        },
        per_filetype = {
          sql = { "dadbod", "buffer" },
          mysql = { "dadbod", "buffer" },
          plsql = { "dadbod", "buffer" },
        },
      },
    },
  },
}
