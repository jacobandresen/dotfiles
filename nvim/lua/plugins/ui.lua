-- Lean UI: classic cmdline, flat statusline, no animations or decorations.
local function markdown_ignore(buf)
  if not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_buf_is_loaded(buf) then return true end
  local buftype = vim.bo[buf].buftype
  if buftype ~= "" and buftype ~= "nofile" then return true end
  local lines = vim.api.nvim_buf_line_count(buf)
  if lines > 10000 or vim.api.nvim_buf_get_offset(buf, lines) > 1024 * 1024 then return true end
  for _, language in ipairs({ "markdown", "markdown_inline" }) do
    local ok, loaded = pcall(vim.treesitter.language.add, language)
    if not ok or not loaded then
      vim.notify_once(
        ("Markdown rendering unavailable: %s parser could not load (%s). Run :TSInstall markdown markdown_inline."):format(language, tostring(loaded)),
        vim.log.levels.WARN
      )
      return true
    end
  end
  return false
end

return {
  {
    "LazyVim/LazyVim",
    opts = {
      colorscheme = "tokyonight-storm",
      news = { lazyvim = false, neovim = false },
    },
  },
  { "akinsho/bufferline.nvim", enabled = false },
  { "folke/noice.nvim", enabled = false },
  { "MunifTanjim/nui.nvim", enabled = false },
  { "folke/todo-comments.nvim", enabled = false },
  { "catppuccin/nvim", enabled = false },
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
        on_close = function(picker) picker.finder.close = picker.finder.abort end,
        sources = {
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
    end,
  },

  {
    "folke/which-key.nvim",
    opts = {
      preset = "helix",
      delay = 400,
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
    opts = {
      enabled = true,
      max_file_size = 1,
      debounce = 150,
      ignore = markdown_ignore,
      anti_conceal = { enabled = false },
      sign = { enabled = false },
      latex = { enabled = false },
    },
  },
}
