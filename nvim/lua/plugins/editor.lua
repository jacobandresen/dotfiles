return {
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

  -- parsers LazyVim and its extras do not already install
  { "nvim-treesitter/nvim-treesitter", opts = { ensure_installed = { "c_sharp", "rust" } } },

  -- database support (util.sidebars closes sibling sidebars automatically on FileType/BufWinEnter)
  {
    "kristijanhusak/vim-dadbod-ui",
    dependencies = {
      { "tpope/vim-dadbod", cmd = "DB" },
      { "kristijanhusak/vim-dadbod-completion", ft = { "sql", "mysql", "plsql" }, dependencies = { "tpope/vim-dadbod" } },
    },
    cmd = { "DBUI", "DBUIToggle", "DBUIClose" },
    keys = {
      { "<leader>Du", function() require("util.project_db").connect() vim.cmd("DBUIToggle") end, desc = "DB Toggle UI" },
      { "<leader>De", function() require("util.db").execute("%") end, desc = "DB Execute Query" },
      { "<leader>Ds", function() require("util.db").execute_statement() end, desc = "DB Execute Statement" },
      { "<leader>De", function() require("util.db").execute("'<,'>") end, mode = "x", desc = "DB Execute Selection" },
    },
    init = function()
      -- machine-local connections (untracked): .local/db.lua returns { name = url }
      local local_dbs = vim.fn.stdpath("config") .. "/.local/db.lua"
      if vim.uv.fs_stat(local_dbs) then
        local ok, dbs = pcall(dofile, local_dbs)
        if ok and type(dbs) == "table" then
          vim.g.dbs = vim.tbl_extend("force", vim.g.dbs or {}, dbs)
        else
          vim.notify("Failed to load " .. local_dbs .. ": " .. tostring(dbs), vim.log.levels.WARN)
        end
      end
      vim.g.db_ui_use_nerd_fonts = 1
      vim.g.db_ui_save_location = vim.fn.stdpath("data") .. "/db_ui"
      vim.g.db_ui_show_help = 0
      -- Saving is separate from executing; avoid accidental duplicate writes.
      vim.g.db_ui_execute_on_save = 0
      vim.api.nvim_create_autocmd("FileType", {
        group = vim.api.nvim_create_augroup("project_db", { clear = true }),
        pattern = { "sql", "mysql", "plsql" },
        callback = function(args)
          if vim.bo[args.buf].buftype == "" then require("util.project_db").connect(args.buf) end
        end,
      })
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
