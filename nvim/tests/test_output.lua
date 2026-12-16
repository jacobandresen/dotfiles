-- Run: nvim --headless -u NONE -i NONE -l nvim/tests/test_output.lua
vim.opt.rtp:prepend(vim.fn.getcwd() .. "/nvim")
local api = vim.api
local output = require("util.test_output")
local temp = vim.fn.tempname()
vim.fn.writefile({ "first run" }, temp)
local chunks = 0
package.loaded["nio"] = { api = api, run = function(callback) callback() end }
package.loaded["neotest.config"] = { strategies = { integrated = {} } }
package.loaded["neotest.client.strategies.integrated"] = function()
  return {
    output = function() return temp end,
    output_stream = function()
      return function()
        if chunks > 0 then
          chunks = chunks - 1
          return "chunk"
        end
      end
    end,
    result = function() return 0 end,
  }
end
local first_tab = api.nvim_get_current_tabpage()
output.open()
local first_buf = output.buffer()
local first_win = vim.fn.bufwinid(first_buf)
local reads = 0
local open = io.open
io.open = function(path, ...)
  if path == temp then reads = reads + 1 end
  return open(path, ...)
end
chunks = 100
local process = output.strategy({}, { position = { path = "/first/test.py", id = "first" } })
vim.cmd.tabnew()
local second_tab = api.nvim_get_current_tabpage()
output.toggle()
local second_buf = output.buffer()
assert(second_buf ~= first_buf, "Tabs must have independent output buffers")
assert(api.nvim_win_is_valid(first_win), "Opening another panel must leave the first one open")
assert(vim.wait(1000, function() return reads > 0 end))
assert(reads == 1, "A burst of output chunks must coalesce into one read")
assert(api.nvim_buf_get_lines(first_buf, 0, 1, false)[1] == "first run")
assert(api.nvim_buf_get_lines(second_buf, 0, 1, false)[1] == "Run a test to see its output.")
assert(api.nvim_get_current_tabpage() == second_tab, "Background refresh must not steal focus")

local tick = api.nvim_buf_get_changedtick(first_buf)
output.refresh(first_tab)
assert(api.nvim_buf_get_changedtick(first_buf) == tick, "Unchanged output must not rewrite the buffer")
output.close()
assert(api.nvim_win_is_valid(first_win), "Closing the second panel must not close the first")
api.nvim_set_current_tabpage(first_tab)
output.close()
local before = reads
vim.fn.writefile({ "completed" }, temp)
assert(process.result() == 0)
vim.wait(200, function() return false end)
assert(reads == before, "Hidden panels must not reread output")
output.open()
assert(api.nvim_buf_get_lines(first_buf, 0, 1, false)[1] == "completed")
assert(vim.wo[vim.fn.bufwinid(first_buf)].winbar:find("results", 1, true))
api.nvim_set_current_tabpage(second_tab)
output.open()
chunks = 100
output.strategy({}, { position = { path = "/second/test.py", id = "second" } })
vim.cmd.tabclose()
assert(not api.nvim_buf_is_valid(second_buf), "Closing a tab must release its output buffer")
vim.wait(200, function() return false end)
assert(api.nvim_win_is_valid(vim.fn.bufwinid(first_buf)))
local client = {
  listeners = {},
  get_position = function(_, id)
    return {
      get_key = function(_, key)
        if key == id then return { data = function() return { type = "test", name = id } end } end
      end,
    }
  end,
}
output(client)
client.listeners.run("same-adapter", "first")
vim.cmd.tabnew()
output.open()
local other_buf = output.buffer()
client.listeners.run("same-adapter", "other")
client.listeners.results("same-adapter", { first = { short = "first result", status = "passed" } }, false)
assert(vim.wait(1000, function() return api.nvim_buf_get_lines(first_buf, 0, 1, false)[1] == "first result" end))
assert(
  api.nvim_buf_get_lines(other_buf, 0, 1, false)[1] == "Running tests: other",
  "Results for one run must not replace another tab's selection"
)
vim.cmd.tabclose()
assert(vim.v.errmsg == "", vim.v.errmsg)
io.open = open
vim.fn.delete(temp)
print("PASS: tab-local output, coalesced refresh, unchanged content, hidden panels, and pending-update cleanup")
