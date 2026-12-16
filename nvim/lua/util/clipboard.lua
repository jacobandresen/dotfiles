local M = {}

function M.configure()
  -- Native OSC 52 detection requires an empty clipboard option. Keep explicit
  -- "+y available without making every paste query the terminal.
  vim.opt.clipboard = ""
  local provider = vim.fn["provider#clipboard#Executable"]()
  vim.g.loaded_clipboard_provider = provider ~= "" and 2 or 0
  if provider ~= "" and provider ~= "OSC 52" then vim.opt.clipboard = "unnamedplus" end
  return provider
end

function M.setup()
  vim.opt.clipboard = ""
  local group = vim.api.nvim_create_augroup("dotfiles_clipboard", { clear = true })
  vim.api.nvim_create_autocmd({ "UIEnter", "TermResponse" }, {
    group = group,
    callback = function(ev)
      vim.schedule(function()
        if ev.event == "UIEnter" or vim.g.loaded_clipboard_provider == 0 then M.configure() end
      end)
    end,
  })
  vim.schedule(M.configure)
end

return M
