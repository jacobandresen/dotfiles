-- Slow formatters (Prettier, CSharpier) run after the write, fast ones before it.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
vim.opt.rtp:prepend(root .. "/nvim")
vim.opt.rtp:prepend(vim.fn.stdpath("data") .. "/lazy/conform.nvim")
local conform = require("conform")
local enabled = true
_G.LazyVim = {
  on_very_lazy = function(fn) fn() end,
  format = {
    enabled = function() return enabled end,
    format = function(opts) conform.format({ bufnr = opts.buf }) end,
  },
}
local function upper(name)
  return { command = "sh", args = { "-c", "sleep 0.2; tr a-z A-Z" }, stdin = true, meta = { name = name } }
end
conform.setup({
  formatters = { prettier = upper("prettier"), fast = upper("fast") },
  formatters_by_ft = { slowtype = { "prettier" }, fasttype = { "fast" } },
})
for _, spec in ipairs(dofile("nvim/lua/plugins/editor.lua")) do
  if spec[1] == "stevearc/conform.nvim" then spec.init() end
end
vim.api.nvim_create_autocmd("BufWritePre", { callback = function(ev) LazyVim.format.format({ buf = ev.buf }) end })

local dir = vim.fn.tempname()
vim.fn.mkdir(dir, "p")
local function open(name, filetype)
  vim.cmd.edit(dir .. "/" .. name)
  vim.bo.filetype = filetype
end
local function disk() return table.concat(vim.fn.readfile(vim.api.nvim_buf_get_name(0)), "\n") end
local function save(text)
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { text })
  vim.cmd("silent write")
  return disk()
end

open("slow", "slowtype")
assert(save("first") == "first", "The first save must not wait for a slow formatter")
assert(vim.wait(2000, function() return disk() == "FIRST" end, 10), "The first save must be formatted afterwards")
assert(not vim.bo.modified, "The formatted text must be saved")

save("second")
vim.api.nvim_buf_set_lines(0, -1, -1, false, { "typed" })
vim.wait(600, function() return false end)
assert(vim.fn.getline(1) == "second" and vim.fn.getline(2) == "typed", "Text typed while formatting must be kept")

enabled = false
save("third")
vim.wait(400, function() return false end)
assert(disk() == "third", "Turning autoformat off must stop slow formatters too")
enabled = true

vim.api.nvim_buf_set_lines(0, 0, -1, false, { "forced" })
LazyVim.format.format({ force = true, buf = 0 })
assert(vim.fn.getline(1) == "FORCED", "An explicit format must finish at once")
vim.cmd("silent write")

open("fast", "fasttype")
assert(save("quick") == "QUICK", "Fast formatters must format before the write")
vim.fn.delete(dir, "rf")
print("PASS: slow formatters run after the write, keep typed text, and honour autoformat")
vim.cmd("qa!")
