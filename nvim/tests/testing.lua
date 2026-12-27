local uv = vim.uv
local temp = vim.fn.tempname()
vim.fn.mkdir(temp, "p")
local function write(path, lines)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.writefile(lines, path)
end
local function git(...)
  local result = vim.system(vim.list_extend({ "git", "-C", temp }, { ... }), { text = true }):wait()
  assert(result.code == 0, result.stderr)
end
git("init", "-b", "main")
write(temp .. "/pytest.ini", { "[pytest]" })
write(temp .. "/test_live.py", {
  "import pytest",
  "import unittest",
  "",
  "def test_pass():",
  "    assert 2 + 2 == 4",
  "",
  "def test_failure():",
  "    assert 2 + 2 == 5, 'expected fixture failure'",
  "",
  "@pytest.mark.skip(reason='fixture skip')",
  "def test_skipped():",
  "    assert False",
  "",
  "class TestStandardLibrary(unittest.TestCase):",
  "    def test_unittest_case(self):",
  "        self.assertEqual(3 + 3, 6)",
})
write(temp .. "/test_stop.py", { "import time", "def test_slow():", "    time.sleep(30)" })
write(temp .. "/node/package.json", { '{"devDependencies":{"vitest":"*"}}' })
write(temp .. "/node/vitest.config.ts", { "export default {}" })
write(temp .. "/node/packages/library/package.json", { '{"name":"library"}' })
write(temp .. "/node/packages/library/example.test.ts", { "test('example', () => {})" })
write(temp .. "/node/packages/library/e2e/example.spec.ts", { "test('not a unit test', () => {})" })
write(temp .. "/first/first.csproj", { "<Project />" })
write(temp .. "/second/second.csproj", { "<Project />" })
write(temp .. "/rust/deep/library/Cargo.toml", {
  "[package]",
  'name = "nvim_test_fixture"',
  'version = "0.1.0"',
  'edition = "2021"',
})
write(temp .. "/rust/deep/library/src/lib.rs", {
  "#[cfg(test)]",
  "mod tests {",
  "    #[test]",
  "    fn adds_numbers() { assert_eq!(2 + 2, 4); }",
  "    #[test]",
  '    fn compares_strings() { assert_eq!("test", "test"); }',
  "}",
  "#[cfg(test)]",
  "mod other_tests {",
  "    #[test]",
  '    fn reports_failure() { assert!(false, "expected Rust fixture failure"); }',
  "}",
})
write(temp .. "/rust/other/library/Cargo.toml", {
  "[package]",
  'name = "nvim_second_fixture"',
  'version = "0.1.0"',
  'edition = "2021"',
})
write(temp .. "/rust/other/library/src/lib.rs", {
  "#[cfg(test)]",
  "mod tests { #[test] fn second_project() { assert_eq!(3 + 3, 6); } }",
})

local env = vim.fn.environ()
env.XDG_STATE_HOME = temp .. "/state"
env.XDG_CACHE_HOME = temp .. "/cache"
env.NVIM_LOG_FILE = temp .. "/nvim.log"
for name in pairs(env) do
  if name:match("^DB_UI_") or name == "DATABASE_URL" or name == "DBUI_URL" or name == "DBUI_NAME" then
    env[name] = nil
  end
end
env = vim.iter(env):map(function(key, value) return key .. "=" .. value end):totable()
local input, output, errors = uv.new_pipe(false), uv.new_pipe(false), uv.new_pipe(false)
local unpacker, replies, sequence, stderr = vim.mpack.Unpacker(), {}, 0, {}
local exited
local process = assert(uv.spawn("nvim", {
  args = { "--embed", "--headless", "-u", "NONE", "-i", "NONE" },
  cwd = temp,
  env = env,
  stdio = { input, output, errors },
}, function(code, signal) exited = { code = code, signal = signal } end))
output:read_start(function(err, data)
  assert(not err, err)
  if not data then return end
  local position = 1
  while position <= #data do
    local message
    message, position = unpacker(data, position)
    if message and message[1] == 1 then replies[message[2]] = message end
  end
end)
errors:read_start(function(_, data)
  if data then stderr[#stderr + 1] = data end
end)
local function rpc(method, ...)
  sequence = sequence + 1
  local id = sequence
  input:write(vim.mpack.encode({ 0, id, method, { ... } }))
  if not vim.wait(15000, function() return replies[id] ~= nil end, 10) then
    error(method .. ": " .. table.concat(stderr) .. "\nEXIT " .. vim.inspect(exited))
  end
  local reply = replies[id]
  if reply[3] ~= vim.NIL then error(vim.inspect(reply[3])) end
  return reply[4]
end
local function lua(code, ...) return rpc("nvim_exec_lua", code, { ... }) end
local function wait(code, message, timeout)
  local deadline = uv.hrtime() + (timeout or 10000) * 1000000
  while uv.hrtime() < deadline do
    if lua(code) then return end
    vim.wait(20)
  end
  local diagnostics = lua([[
    local info = {
      notifications = probe.notifications,
      warnings = probe.warnings,
      adapters = require("neotest").state.adapter_ids(),
      current_filetype = vim.bo.filetype,
      windows = {},
      last_run = probe.last_run,
      last_results = probe.last_results,
    }
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      info.windows[#info.windows + 1] = vim.bo[vim.api.nvim_win_get_buf(win)].filetype
    end
    return vim.inspect(info)
  ]])
  error(message .. ": " .. table.concat(stderr) .. "\n" .. diagnostics)
end

local ok, failure = pcall(function()
  rpc("nvim_ui_attach", 140, 40, { rgb = true, ext_linegrid = true })
  lua(
    [[
    local root, temp = ...
    _G.fixture = temp
    vim.opt.rtp:prepend(root .. "/nvim")
    vim.o.loadplugins = true
    require("config.lazy")
    vim.g.taskbay = vim.tbl_extend("force", vim.g.taskbay or {}, { startup_agent = false })
    vim.g.dbs = vim.empty_dict()
    vim.g.db_ui_save_location = temp .. "/db-ui"
    vim.g.db_ui_tmp_query_location = temp .. "/queries"
    local config, plugin = require("lazy.core.config"), require("lazy.core.plugin")
    for _, name in ipairs({ "mason.nvim", "mason-lspconfig.nvim", "nvim-treesitter" }) do
      if config.plugins[name] then plugin.values(config.plugins[name], "opts", false).ensure_installed = {} end
    end
    _G.probe = { runs = 0, completed = 0, notifications = {}, warnings = {} }
    local notify = vim.notify
    vim.notify = function(message, level, opts)
      if level and level >= vim.log.levels.ERROR then probe.notifications[#probe.notifications + 1] = message end
      if level == vim.log.levels.WARN then probe.warnings[#probe.warnings + 1] = message end
      return notify(message, level, opts)
    end
    local neotest = assert(config.plugins.neotest, "Neotest spec missing")
    local user_opts = neotest.opts
    neotest.opts = function(plug, opts)
      opts = user_opts(plug, opts) or opts
      opts.consumers = vim.tbl_extend("force", opts.consumers or {}, {
        probe = function(client)
          probe.client = client
          client.listeners.run = function(_, id)
            probe.runs = probe.runs + 1
            probe.last_run = id
          end
          client.listeners.results = function(_, results, partial)
            if not partial then
              probe.completed = probe.completed + 1
              probe.last_results = results
            end
          end
        end,
      })
      return opts
    end
    _G.file_counts = function(path)
      local nt = require("neotest")
      for _, adapter in ipairs(nt.state.adapter_ids()) do
        local positions = nt.state.positions(adapter)
        local file = positions and positions:get_key(path)
        if file then
          local results = probe.client:get_results(adapter)
          local counts = { total = 0, passed = 0, failed = 0, skipped = 0 }
          for _, position in file:iter() do
            if position.type == "test" then
              counts.total = counts.total + 1
              local result = results[position.id]
              if result then counts[result.status] = (counts[result.status] or 0) + 1 end
            end
          end
          if counts.total > 0 then return counts end
        end
      end
      return { total = 0 }
    end
    _G.open_test = function(path, cwd)
      vim.cmd.tcd(cwd)
      vim.cmd.edit(path)
    end
    assert(not package.loaded.neotest, "Startup must not load Neotest")
    open_test(temp .. "/test_live.py", temp)
  ]],
    vim.fn.getcwd(),
    temp
  )

  -- File explorer replaced by Test Summary on <leader>ts
  rpc("nvim_input", " e")
  wait("return #Snacks.picker.get({source = 'explorer'}) == 1", "File Explorer must open")
  rpc("nvim_input", " ts")
  wait("return require('neotest').state ~= nil", "Test Summary key did not load Neotest")
  wait("return file_counts(fixture .. '/test_live.py').total == 4", "Python discovery failed", 15000)

  lua([[
    local testing = require("util.testing")
    local file = fixture .. "/node/packages/library/example.test.ts"
    local adapter = testing.node_adapter("vitest")
    assert(adapter.root(file) == fixture .. "/node")
    assert(adapter.is_test_file(file), "Parent Vitest configuration must work across package boundaries")
    assert(not adapter.is_test_file(fixture .. "/node/packages/library/e2e/example.spec.ts"))
    assert(testing.node_root(fixture .. "/not-a-project/file.test.js", "jest") == nil)
    assert(not testing.filter_dir("API.FF.IntegrationTests"))
    local dotnet
    for _, candidate in ipairs(require("neotest.config").adapters) do
      if candidate.name == ".NET" then dotnet = candidate end
    end
    assert(dotnet and dotnet.root(fixture .. "/first") == fixture .. "/first")
    assert(dotnet.root(fixture .. "/second") == fixture .. "/second")
    assert(#Snacks.picker.get({source = "explorer"}) == 0, "Opening Test Summary must close File Explorer")
    _G.codewin = vim.api.nvim_get_current_win()
  ]])

  -- Run Python test file and check built-in output panel
  rpc("nvim_input", " tO")
  rpc("nvim_input", " tt")
  wait(
    [[
    local c = file_counts(fixture .. "/test_live.py")
    return c.passed == 2 and c.failed == 1 and c.skipped == 1 and probe.completed > 0
  ]],
    "Python pass, failure, skip and unittest results must be reported",
    15000
  )
  wait(
    [[
    local buf = require("neotest").output_panel.buffer()
    local text = buf and table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n") or ""
    return text:find("expected fixture failure", 1, true) ~= nil
  ]],
    "Failure details must appear in Neotest's built-in output panel"
  )

  -- Run single selected test from summary tree
  lua([[
    _G.previous_tree_run = probe.completed
    require("neotest").summary:expand(fixture .. "/test_live.py", true)
  ]])
  wait(
    [[
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      local buf = vim.api.nvim_win_get_buf(win)
      if vim.bo[buf].filetype == "neotest-summary" then
        for row, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
          if line:find("test_unittest_case", 1, true) then
            vim.api.nvim_set_current_win(win)
            vim.api.nvim_win_set_cursor(win, { row, 0 })
            return true
          end
        end
      end
    end
    return false
  ]],
    "The test tree must expose the selected unittest case"
  )
  rpc("nvim_input", " tr")
  wait(
    "return probe.completed > previous_tree_run and probe.last_run:match('::test_unittest_case$')",
    "Space t r in the test tree must run the selected test"
  )
  lua([[
    assert(probe.last_results[probe.last_run].status == "passed")
    assert(not probe.last_results[fixture .. "/test_live.py::test_pass"])
    vim.api.nvim_set_current_win(codewin)
  ]])

  -- Stop running test
  lua("open_test(fixture .. '/test_stop.py', fixture); _G.runs_before_stop = probe.runs")
  wait("return file_counts(fixture .. '/test_stop.py').total == 1", "Stop fixture discovery failed")
  rpc("nvim_input", " tt")
  wait(
    "return probe.runs > runs_before_stop and probe.client:is_running(fixture .. '/test_stop.py')",
    "Stop fixture must be running before cancellation"
  )
  rpc("nvim_input", " tS")
  wait(
    "return not probe.client:is_running(fixture .. '/test_stop.py')",
    "Stop did not finish the test run",
    5000
  )
  lua("assert(file_counts(fixture .. '/test_stop.py').passed == 0, 'Cancelled tests must not pass')")

  -- Sidebar mutual exclusion (Files <-> Database <-> Tests) preserving unsaved SQL
  lua([[
    _G.query = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(query, fixture .. "/sidebar-query.sql")
    vim.api.nvim_buf_set_lines(query, 0, -1, false, { "SELECT 'keep this query';" })
    vim.bo[query].filetype = "sql"
    _G.previous_code = vim.api.nvim_win_get_buf(codewin)
    vim.api.nvim_win_set_buf(codewin, query)
    _G.sidebar_counts = function()
      local counts = { tests = 0, files = #Snacks.picker.get({ source = "explorer" }), database = 0 }
      for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        local ft = vim.bo[vim.api.nvim_win_get_buf(win)].filetype
        if ft == "neotest-summary" then counts.tests = counts.tests + 1 end
        if ft == "dbui" then counts.database = counts.database + 1 end
      end
      return counts
    end
    _G.open_sidebar = function(kind)
      if kind == "tests" then require("neotest").summary.open()
      elseif kind == "files" then Snacks.explorer({ cwd = fixture })
      else vim.cmd.DBUI() end
    end
  ]])
  for _, kind in ipairs({ "tests", "files", "database", "tests", "database", "files", "tests" }) do
    lua("open_sidebar(...)", kind)
    wait(
      "local c = sidebar_counts(); return c." .. kind .. " == 1 and c.tests + c.files + c.database == 1",
      "Only the selected " .. kind .. " sidebar must remain open"
    )
    lua([[
      assert(vim.api.nvim_buf_is_valid(query) and vim.bo[query].modified, "Sidebar switching must preserve unsaved SQL")
    ]])
  end
  lua("vim.api.nvim_set_current_win(codewin); vim.api.nvim_win_set_buf(codewin, previous_code)")

  -- Nested Rust workspace discovery & Cargo execution across two crates
  wait(
    "return file_counts(fixture .. '/rust/deep/library/src/lib.rs').total == 3",
    "Deep Rust tests must be discovered automatically",
    45000
  )
  lua("open_test(fixture .. '/rust/deep/library/src/lib.rs', fixture); require('util.testing').run(vim.api.nvim_buf_get_name(0))")
  wait(
    [[
    local c = file_counts(fixture .. '/rust/deep/library/src/lib.rs')
    return c.passed == 2 and c.failed == 1
  ]],
    "Cargo must run both modules and report the deliberate failure",
    45000
  )
  wait(
    "return file_counts(fixture .. '/rust/other/library/src/lib.rs').total == 1",
    "Second Cargo project must be discovered in the same workspace",
    45000
  )
  lua("open_test(fixture .. '/rust/other/library/src/lib.rs', fixture); require('util.testing').run(vim.api.nvim_buf_get_name(0))")
  wait(
    "return file_counts(fixture .. '/rust/other/library/src/lib.rs').passed == 1",
    "Second Cargo project's unit tests must pass",
    45000
  )
  lua("assert(#probe.notifications == 0, table.concat(probe.notifications, '\\n'))")
end)

process:kill("sigterm")
if not vim.wait(3000, function() return exited ~= nil end, 20) then
  process:kill("sigkill")
  vim.wait(1000, function() return exited ~= nil end, 20)
end
for _, handle in ipairs({ input, output, errors, process }) do
  if not handle:is_closing() then handle:close() end
end
vim.fn.delete(temp, "rf")
if not ok then
  io.stderr:write(tostring(failure) .. "\n")
  vim.cmd("cquit 1")
end
print("PASS: lazy test summary, built-in output panel, cancellation, sidebar mutual exclusion, and nested Rust crates")
vim.cmd("qa!")
