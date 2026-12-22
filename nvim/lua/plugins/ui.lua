-- Lean UI: classic cmdline, flat statusline, no animations or decorations.
return {
  {
    "LazyVim/LazyVim",
    opts = {
      colorscheme = "tokyonight-storm",
      news = { lazyvim = false, neovim = false }, -- no changelog popups
    },
  },
  { "akinsho/bufferline.nvim", enabled = false },
  { "folke/noice.nvim", enabled = false }, -- native cmdline/messages
  { "MunifTanjim/nui.nvim", enabled = false }, -- only pulled in by noice
  { "folke/todo-comments.nvim", enabled = false },
  {
    "folke/tokyonight.nvim",
    lazy = false,
    priority = 1000,
    opts = {
      style = "storm",
      styles = { comments = { italic = false } },
      on_highlights = function(highlights)
        highlights.Normal = { fg = "#c0caf5", bg = "#1f2335" }
        highlights.Comment = { fg = "#565f89" }
        highlights.LineNr = { fg = "#565f89" }
        highlights.CursorLineNr = { fg = "#7aa2f7", bold = true }
        highlights["@comment"] = { link = "Comment" }
        highlights.SpellBad = { underline = true, strikethrough = false, cterm = { underline = true, strikethrough = false } }
      end,
    },
  },
  { "catppuccin/nvim", enabled = false },

  {
    "folke/snacks.nvim",
    opts = {
      dashboard = { enabled = false },
      indent = { enabled = false },
      scope = { enabled = false },
      scroll = { enabled = false },
      words = { enabled = false },
      notifier = { style = "minimal", top_down = false },
      picker = {
        -- Snacks swaps the finder's task when closing; a search still loading then fails on the closed picker.
        on_close = function(picker) picker.finder.close = picker.finder.abort end,
        sources = {
          -- bare tree: no search box (press / or i to filter), narrower
          explorer = { layout = { hidden = { "input" }, layout = { width = 30 } } },
        },
      },
      styles = { notification = { wo = { winblend = 0 } } },
    },
  },

  {
    "nvim-lualine/lualine.nvim",
    opts = function(_, opts)
      opts.options.section_separators = ""
      opts.options.component_separators = ""
      opts.sections.lualine_a = { { "mode", fmt = function(m) return m:sub(1, 1) end } }
      opts.sections.lualine_y = { "location" }
      opts.sections.lualine_z = {}
      table.insert(opts.sections.lualine_c, function() return require("taskbay").statusline() end)
      table.insert(opts.sections.lualine_c, function() return require("util.testing").statusline() end)
      table.insert(opts.sections.lualine_c, {
        function() return require("util.dotnet").statusline() end,
        color = function() return require("util.dotnet").is_problem() and "DiagnosticError" or "DiagnosticWarn" end,
      })
    end,
  },

  {
    "saghen/blink.cmp",
    opts = {
      completion = {
        menu = { draw = { treesitter = {} } }, -- plain labels, cheaper redraws
        documentation = { auto_show_delay_ms = 500 },
      },
    },
  },

  {
    "folke/which-key.nvim",
    opts = {
      preset = "helix",
      delay = 400,
      -- no popup on plain v/V; Space still opens it in Visual mode
      triggers = { { "<auto>", mode = "nso" }, { "<leader>", mode = "x" } },
      icons = { mappings = false, separator = " " },
      spec = {
        { "<leader>a", group = "ai" },
        { "<leader>D", group = "database" },
        { "<leader>d", group = "debug" },
        { "<leader>t", group = "tests" },
      },
    },
  },

  {
    "MeanderingProgrammer/render-markdown.nvim",
    ft = { "markdown" },
    dependencies = { "nvim-treesitter/nvim-treesitter" },
    keys = {
      { "<leader>um", "<cmd>RenderMarkdown buf_toggle<cr>", ft = "markdown", desc = "Toggle Markdown Rendering" },
    },
    opts = function() return require("util.markdown").opts end,
  },
}
