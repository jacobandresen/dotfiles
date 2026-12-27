vim.opt.rtp:prepend(vim.fn.getcwd() .. "/nvim")
local temp = vim.fn.tempname()
vim.fn.mkdir(temp, "p")
local messages = {}
vim.notify = function(message) messages[#messages + 1] = message end

-- Clipboard provider selection in config/options.lua
local executable = vim.fn["provider#clipboard#Executable"]
local custom = { name = "custom clipboard" }
vim.g.clipboard = custom
local current_provider = ""
vim.fn["provider#clipboard#Executable"] = function()
  assert(vim.o.clipboard == "", "Allow native OSC 52 detection")
  return current_provider
end
dofile("nvim/lua/config/options.lua")
for _, provider in ipairs({ "xclip", "wl-copy", "pbcopy", "OSC 52", "" }) do
  current_provider = provider
  vim.api.nvim_exec_autocmds("UIEnter", { group = "dotfiles_clipboard" })
  vim.wait(50, function() return false end)
  local expected = provider ~= "" and provider ~= "OSC 52" and "unnamedplus" or ""
  assert(vim.o.clipboard == expected, provider)
  assert(vim.g.loaded_clipboard_provider == (provider ~= "" and 2 or 0))
  assert(vim.deep_equal(vim.g.clipboard, custom), "Explicit provider configuration must be preserved")
end
current_provider = "OSC 52"
vim.api.nvim_exec_autocmds("TermResponse", { group = "dotfiles_clipboard" })
assert(
  vim.wait(100, function() return vim.g.loaded_clipboard_provider == 2 end),
  "Late terminal capability detection must enable the provider"
)
assert(vim.o.clipboard == "", "OSC 52 must not enable implicit paste queries")
vim.fn["provider#clipboard#Executable"] = executable
vim.g.clipboard = nil

-- AI plugin specs (native inline completion + taskbay --no-mcp)
local ai_specs = dofile("nvim/lua/plugins/ai.lua")
assert(#ai_specs == 2, "ai.lua should configure only nvim-lspconfig (copilot) and taskbay.nvim")
assert(ai_specs[1][1] == "neovim/nvim-lspconfig" and ai_specs[1].opts.servers.copilot.mason == false)
assert(ai_specs[2][1] == "jacobandresen/taskbay.nvim" and vim.tbl_contains(ai_specs[2].opts.pi.args, "--no-mcp"))

-- Debugger target validation in plugins/dap.lua
local dap = {
  ABORT = {},
  adapters = {},
  configurations = {},
  listeners = { after = { event_initialized = {} }, before = { event_terminated = {}, event_exited = {} } },
}
package.loaded.dap = dap
package.loaded.dapui = { setup = function() end, open = function() end, close = function() end }
package.loaded["dap.utils"] = { pick_process = function() end }
dofile("nvim/lua/plugins/dap.lua")[1].config()
local select_program = dap.configurations.c[1].program
local input = vim.fn.input
vim.fn.input = function(opts)
  assert(opts.cancelreturn == "")
  return ""
end
assert(select_program() == dap.ABORT)
vim.fn.input = function() error("Vim:Interrupt") end
local before = #messages
assert(select_program() == dap.ABORT and #messages == before, "Cancellation should not show an error")
vim.fn.input = function() return temp .. "/missing" end
assert(select_program() == dap.ABORT)
assert(messages[#messages]:find("not a readable file", 1, true))
vim.fn.input = function() return temp end
assert(select_program() == dap.ABORT, "A directory is not a debug target")
local target = temp .. "/target with spaces.dll"
vim.fn.writefile({ "fixture" }, target)
vim.fn.input = function() return target end
assert(dap.configurations.c[1].program() == target, "A readable file is a debug target")
vim.fn.input = input
vim.fn.delete(temp, "rf")
print("PASS: clipboard provider selection, AI plugin specs, and debugger cancellation/validation")
