-- Run: nvim --headless -u NONE -i NONE -l nvim/tests/configuration.lua
vim.opt.rtp:prepend(vim.fn.getcwd() .. "/nvim")
local temp = vim.fn.tempname()
vim.fn.mkdir(temp, "p")
local messages = {}
vim.notify = function(message) messages[#messages + 1] = message end

local clipboard = require("util.clipboard")
local executable = vim.fn["provider#clipboard#Executable"]
local custom = { name = "custom clipboard" }
vim.g.clipboard = custom
for _, provider in ipairs({ "xclip", "wl-copy", "pbcopy", "OSC 52", "" }) do
  vim.fn["provider#clipboard#Executable"] = function()
    assert(vim.o.clipboard == "", "Allow native OSC 52 detection")
    return provider
  end
  clipboard.configure()
  local expected = provider ~= "" and provider ~= "OSC 52" and "unnamedplus" or ""
  assert(vim.o.clipboard == expected, provider)
  assert(vim.g.loaded_clipboard_provider == (provider ~= "" and 2 or 0))
  assert(vim.deep_equal(vim.g.clipboard, custom), "Explicit provider configuration must be preserved")
end
local detected = ""
vim.fn["provider#clipboard#Executable"] = function() return detected end
clipboard.setup()
vim.wait(20, function() return false end)
assert(vim.g.loaded_clipboard_provider == 0)
detected = "OSC 52"
vim.api.nvim_exec_autocmds("TermResponse", { group = "dotfiles_clipboard" })
assert(
  vim.wait(100, function() return vim.g.loaded_clipboard_provider == 2 end),
  "Late terminal capability detection must enable the provider"
)
assert(vim.o.clipboard == "", "OSC 52 must not enable implicit paste queries")
vim.fn["provider#clipboard#Executable"] = executable
vim.g.clipboard = nil

vim.env.PI_CODING_AGENT_DIR = temp
local function model(json)
  if json then vim.fn.writefile({ json }, temp .. "/settings.json") end
  local plugins = dofile("nvim/lua/plugins/ai.lua")
  vim.wait(20, function() return false end)
  return plugins[1].opts.provider_options.openai_fim_compatible.model
end
assert(model() == "mellum")
assert(model() == "mellum")
assert(#messages == 1 and messages[1]:find("could not read settings", 1, true))
assert(model("{broken") == "mellum")
assert(model("[]") == "mellum")
assert(#messages == 2 and messages[2]:find("expected a JSON object", 1, true))
for _, value in ipairs({ '""', '"   "', "false", "42", "{}" }) do
  assert(model('{"defaultProvider":"ollama","defaultModel":' .. value .. "}") == "mellum")
end
assert(#messages == 3, "The same invalid-model warning should only appear once")
assert(model('{"defaultProvider":"ollama","defaultModel":"local-model"}') == "local-model")
assert(model('{"defaultProvider":"anthropic","defaultModel":"cloud-model"}') == "mellum")
assert(#messages == 3, "A valid cloud-provider configuration is not an error")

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
assert(dap.configurations.cs[1].program() == target, "Managed DLLs need not be executable")
vim.fn.input = input
vim.fn.delete(temp, "rf")
print("PASS: clipboard provider selection, AI configuration warnings, and debugger cancellation/validation")
