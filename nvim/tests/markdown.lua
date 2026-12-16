-- Run: nvim --headless -u NONE -i NONE -l nvim/tests/markdown.lua
-- Requires installed render-markdown.nvim and markdown/markdown_inline parsers.
vim.opt.rtp:prepend(vim.fn.getcwd() .. "/nvim")
vim.opt.rtp:append(vim.fn.stdpath("data") .. "/lazy/render-markdown.nvim")
local markdown = require("util.markdown")
local api = vim.api
local function buffer(lines, scratch)
  local buf = api.nvim_create_buf(not scratch, scratch or false)
  api.nvim_set_current_buf(buf)
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  return buf
end

local add = vim.treesitter.language.add
local notify = vim.notify
local warnings, calls = {}, 0
vim.notify = function(message, level)
  assert(level == vim.log.levels.WARN)
  warnings[#warnings + 1] = message
end
vim.treesitter.language.add = function()
  calls = calls + 1
  return true
end

local large = buffer({ string.rep("x", 1024 * 1024) })
assert(markdown.ignore(large), "Unsaved buffers must respect the byte limit")
api.nvim_buf_set_lines(large, 0, -1, false, vim.fn["repeat"]({ "" }, 10001))
assert(markdown.ignore(large), "Many short lines must also be bounded")
vim.bo[large].buftype = "prompt"
api.nvim_buf_set_lines(large, 0, -1, false, { "# Prompt" })
assert(markdown.ignore(large), "Special buffers should not attach")
api.nvim_buf_delete(large, { force = true })
assert(markdown.ignore(large), "Deleted buffers must be harmless")
local unloaded = buffer({ "# Hidden" })
api.nvim_buf_delete(unloaded, { force = true, unload = true })
assert(markdown.ignore(unloaded), "Unloaded buffers must be harmless")
assert(calls == 0, "Rejected buffers must not load parsers")

local preview = buffer({ "# Preview" }, true)
assert(not markdown.ignore(preview), "Scratch previews should still render")
local normal = buffer({ "# Heading", "", "**bold** and [link](https://example.com)" })
assert(not markdown.ignore(normal), "Ordinary Markdown should render")
for _, failure in ipairs({ "missing", "incompatible" }) do
  vim.treesitter.language.add = function(language)
    if language == "markdown" then return true end
    if failure == "incompatible" then error("incompatible parser") end
    return nil
  end
  assert(markdown.ignore(normal), "A failed inline parser must prevent attachment")
  assert(markdown.ignore(normal))
end
assert(#warnings == 2, "Repeated parser failures should notify only once per error")
assert(warnings[1]:find("TSInstall markdown markdown_inline", 1, true))
vim.treesitter.language.add = add
vim.notify = notify
assert(not markdown.ignore(normal), "Parser failures must not be cached after recovery")

local renderer = require("render-markdown")
local spec
for _, plugin in ipairs(dofile("nvim/lua/plugins/ui.lua")) do
  if plugin[1] == "MeanderingProgrammer/render-markdown.nvim" then spec = plugin end
end
renderer.setup(assert(spec).opts())
local errors = require("render-markdown.state").validate()
assert(vim.tbl_isempty(errors), vim.inspect(errors))
vim.cmd.runtime("plugin/render-markdown.lua")
local manager = require("render-markdown.core.manager")
local namespace = api.nvim_create_namespace("render-markdown.nvim")
local function marks(buf) return api.nvim_buf_get_extmarks(buf, namespace, 0, -1, {}) end
vim.bo[normal].filetype = "markdown"
assert(manager.attached(normal))
assert(vim.wait(2000, function() return #marks(normal) > 0 end), "Markdown must actually render")
vim.cmd("RenderMarkdown buf_toggle")
assert(vim.wait(2000, function() return #marks(normal) == 0 end), "Buffer toggle must clear decorations")
vim.cmd("RenderMarkdown buf_toggle")
assert(vim.wait(2000, function() return #marks(normal) > 0 end), "Buffer toggle must restore rendering")

local malformed = buffer({ "# Incomplete", "", "| a | b |", "| - |", "```unknown", "**unfinished" })
vim.bo[malformed].filetype = "markdown"
assert(manager.attached(malformed))
assert(vim.wait(2000, function() return #marks(malformed) > 0 end), "Incomplete Markdown must remain usable")
api.nvim_buf_set_lines(malformed, 0, -1, false, { "# Edited" })
api.nvim_exec_autocmds("TextChanged", { buffer = malformed })
api.nvim_buf_delete(malformed, { force = true })
vim.wait(300, function() return false end)
assert(vim.v.errmsg == "", vim.v.errmsg)
print("PASS: Markdown guards, parser recovery, rendering, toggling, and pending-update deletion")
