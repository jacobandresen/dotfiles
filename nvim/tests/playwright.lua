-- Run: nvim --headless -u NONE -i NONE -l nvim/tests/playwright.lua
-- Requires installed Neotest adapters and the TypeScript parser.
vim.opt.rtp:prepend(vim.fn.getcwd() .. "/nvim")
for _, plugin in ipairs({ "neotest", "nvim-nio", "plenary.nvim", "neotest-playwright", "neotest-vitest" }) do
  vim.opt.rtp:append(vim.fn.stdpath("data") .. "/lazy/" .. plugin)
end
local temp = vim.fn.tempname()
local function write(path, lines, executable)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.writefile(lines, path)
  if executable then vim.fn.setfperm(path, "rwx------") end
end
write(temp .. "/.git", { "fixture boundary" })
local fixture = {
  "import { test, expect } from '@playwright/test';",
  "test.describe('browser', () => {",
  "  test('works', async () => { expect(true).toBe(true); });",
  "  test.skip('skipped', async () => {});",
  "});",
}
local first, second = temp .. "/apps/first", temp .. "/apps/second"
write(first .. "/playwright.config.ts", { "export default {}" })
write(second .. "/playwright.config.mjs", { "export default {}" })
write(first .. "/e2e/example.spec.ts", fixture)
write(second .. "/e2e/example.spec.ts", fixture)
write(first .. "/node_modules/.bin/playwright", { "#!/bin/sh", "exit 0" }, true)
write(temp .. "/node_modules/.bin/playwright", { "#!/bin/sh", "exit 0" }, true)
write(first .. "/vitest.config.ts", { "export default {}" })
write(first .. "/unit.test.ts", { "test('unit', () => {});" })
write(temp .. "/unrelated/example.spec.ts", fixture)
write(first .. "/node_modules/ignored.spec.ts", fixture)
write(first .. "/integration/ignored.spec.ts", fixture)
write(first .. "/e2e/test_browser.py", { "def test_browser(): pass" })
write(temp .. "/isolated/.git", { "fixture boundary" })
write(temp .. "/isolated/playwright.config.js", { "module.exports = {}" })

local testing = require("util.testing")
local playwright = testing.playwright_adapter()
local vitest = testing.node_adapter("vitest")
local python_calls = 0
local python = {
  name = "Python",
  root = function() return temp end,
  filter_dir = testing.filter_dir,
  is_test_file = function(path)
    if path:match("%.py$") then
      python_calls = python_calls + 1
      return true
    end
    return false
  end,
}
require("neotest.config").setup({
  adapters = { python, vitest, playwright },
  discovery = { filter_dir = testing.discovery_filter_dir },
})
local nio = require("nio")
local finished, failure
nio.run(function()
  local paths = require("util.test_workspace").find_tests(temp)
  table.sort(paths)
  local expected = { first .. "/e2e/example.spec.ts", first .. "/unit.test.ts", second .. "/e2e/example.spec.ts" }
  table.sort(expected)
  assert(vim.deep_equal(paths, expected), vim.inspect(paths))
  assert(python_calls == 0, "Unit adapters must not visit e2e directories")
  assert(not vitest.is_test_file(first .. "/e2e/example.spec.ts"))
  assert(not playwright.is_test_file(temp .. "/unrelated/example.spec.ts"))
  assert(playwright.root(second .. "/e2e/example.spec.ts") == second)

  local trees = nio.gather({
    function() return playwright.discover_positions(first .. "/e2e/example.spec.ts") end,
    function() return playwright.discover_positions(second .. "/e2e/example.spec.ts") end,
  })
  for index, tree in ipairs(trees) do
    local root = index == 1 and first or second
    local count = 0
    for _, pos in tree:iter() do
      if pos.type == "test" then
        count = count + 1
        assert(pos.path == root .. "/e2e/example.spec.ts")
      end
    end
    assert(count == 2, "Static discovery must find normal and skipped tests")
  end
  local cwd = vim.fn.getcwd()
  local specs = nio.gather({
    function() return playwright.build_spec({ tree = trees[1], extra_args = { "--workers=1" } }) end,
    function() return playwright.build_spec({ tree = trees[2] }) end,
  })
  assert(vim.fn.getcwd() == cwd, "Discovery and runs must not change editor cwd")
  assert(specs[1].cwd == first and specs[2].cwd == second)
  assert(specs[1].command[1] == first .. "/node_modules/.bin/playwright")
  assert(specs[2].command[1] == temp .. "/node_modules/.bin/playwright", "Use hoisted dependencies")
  assert(vim.tbl_contains(specs[1].command, "--config=" .. first .. "/playwright.config.ts"))
  assert(vim.tbl_contains(specs[2].command, "--config=" .. second .. "/playwright.config.mjs"))
  assert(vim.tbl_contains(specs[1].command, "--workers=1"))
  assert(specs[1].context.results_path ~= specs[2].context.results_path)
  for _, pos in trees[2]:iter() do
    if pos.type == "test" then
      local spec = playwright.build_spec({ tree = trees[2]:get_key(pos.id) })
      assert(spec.command[#spec.command] == pos.path .. ":" .. (pos.range[1] + 1))
      assert(spec.cwd == second)
      break
    end
  end
  local exepath = vim.fn.exepath
  vim.fn.exepath = function() return "" end
  local ok, err = pcall(testing.node_binary, temp .. "/isolated", "playwright")
  vim.fn.exepath = exepath
  assert(
    not ok and tostring(err):find("Install playwright dependencies", 1, true),
    "Missing binaries must report an actionable error, without crossing repository boundaries"
  )
end, function(ok, err)
  failure = not ok and err or nil
  finished = true
end)
assert(vim.wait(15000, function() return finished end), "Playwright checks timed out")
vim.fn.delete(temp, "rf")
assert(not failure, failure)
print("PASS: E2E discovery, unit exclusions, concurrent nested projects, and per-test Playwright commands")
