return {
  -- Slow formatters (Prettier, CSharpier) run after the write so saving never blocks;
  -- fast formatters keep LazyVim's synchronous format-before-write.
  {
    "stevearc/conform.nvim",
    init = function()
      LazyVim.on_very_lazy(function()
        local slow = { prettier = true, csharpier = true }
        local conform
        local function is_slow(buf)
          local formatters = conform.formatters_by_ft[vim.bo[buf].filetype]
          return type(formatters) == "table" and slow[formatters[1]] == true
        end
        local format = LazyVim.format.format
        LazyVim.format.format = function(opts)
          opts = opts or {}
          if not conform then
            conform = require("conform")
            conform.setup({
              format_after_save = function(buf)
                if is_slow(buf) and LazyVim.format.enabled(buf) then return { timeout_ms = 3000 } end
              end,
            })
          end
          if opts.force or not is_slow(opts.buf or vim.api.nvim_get_current_buf()) then return format(opts) end
        end
      end)
    end,
    opts = function(_, opts)
      opts.formatters_by_ft = vim.tbl_extend("force", opts.formatters_by_ft or {}, {
        json = { "jq" },
        rust = { "rustfmt" },
        cpp = { "clang-format" },
        c = { "clang-format" },
        cs = { "csharpier" },
        python = { "ruff_organize_imports", "ruff_format" },
        go = { "goimports" },
      })
      for _, ft in ipairs({
        "javascript", "typescript", "javascriptreact", "typescriptreact",
        "jsonc", "yaml", "markdown", "html", "css",
      }) do
        opts.formatters_by_ft[ft] = { "prettier" }
      end
    end,
  },

  {
    "nvim-treesitter/nvim-treesitter",
    opts = {
      ensure_installed = {
        "c_sharp", "rust",
        "fennel", "clojure", "scheme", "racket", "commonlisp", "janet_simple",
      },
    },
  },

  {
    "kristijanhusak/vim-dadbod-ui",
    dependencies = {
      { "tpope/vim-dadbod", cmd = "DB" },
      { "kristijanhusak/vim-dadbod-completion", ft = { "sql", "mysql", "plsql" }, dependencies = { "tpope/vim-dadbod" } },
    },
    cmd = { "DBUI", "DBUIToggle", "DBUIClose" },
    keys = {
      { "<leader>Du", function() require("util.db").connect() vim.cmd("DBUIToggle") end, desc = "DB Toggle UI" },
      { "<leader>De", function() require("util.db").execute() end, mode = { "n", "x" }, desc = "DB Execute" },
    },
    init = function()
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
      vim.g.db_ui_execute_on_save = 0
      vim.api.nvim_create_autocmd("FileType", {
        group = vim.api.nvim_create_augroup("project_db", { clear = true }),
        pattern = { "sql", "mysql", "plsql" },
        callback = function(args)
          if vim.bo[args.buf].buftype == "" then require("util.db").connect(args.buf) end
        end,
      })
      vim.api.nvim_create_autocmd("FileType", {
        group = vim.api.nvim_create_augroup("dbui_keys", { clear = true }),
        pattern = "dbui",
        callback = function(args)
          vim.keymap.set("n", "<Esc>", "<cmd>DBUIClose<cr>", { buffer = args.buf, desc = "Close Database UI" })
        end,
      })
    end,
  },

  {
    "saghen/blink.cmp",
    opts = {
      completion = {
        menu = { draw = { treesitter = {} } },
        documentation = { auto_show_delay_ms = 500 },
      },
      sources = {
        providers = {
          dadbod = { name = "Dadbod", module = "vim_dadbod_completion.blink" },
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
