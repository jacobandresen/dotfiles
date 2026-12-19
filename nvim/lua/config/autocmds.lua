require("util.sidebars").setup()
require("util.format").setup()
require("util.dotnet").setup()

-- Replace LazyVim's checktime augroup so BufEnter is included without firing
-- twice on FocusGained / TermLeave. Neovim enables 'autoread' by default.
vim.api.nvim_create_autocmd({ "FocusGained", "TermClose", "TermLeave", "BufEnter" }, {
  group = vim.api.nvim_create_augroup("lazyvim_checktime", { clear = true }),
  callback = function()
    vim.schedule(function()
      if vim.fn.mode() ~= "c" and vim.bo.buftype == "" then vim.cmd("checktime") end
    end)
  end,
})
