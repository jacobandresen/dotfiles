local M = {}
local client
local scanned, scanning, batches = {}, {}, {}

local function norm(path) return vim.fs.normalize(vim.fn.fnamemodify(path, ":p")) end

local function directory_arg(args)
  local sel = type(args) == "string" and { args } or args or {}
  local path = sel[1]
  local stat = path and vim.uv.fs_stat(path)
  return stat and stat.type == "directory" and path or nil, sel
end

function M.is_complete(root)
  root = norm(root)
  return scanned[root] == true and not scanning[root]
end

function M.find_tests(root)
  local nio = require("nio")
  local adapters = require("neotest.config").adapters
  local directories, tests = { { path = root, adapters = adapters } }, {}
  local filter_dir = require("util.testing").discovery_filter_dir
  while #directories > 0 do
    local entry = table.remove(directories)
    local dir = entry.path
    local err, scan = nio.uv.fs_scandir(dir)
    assert(scan, "Cannot discover test projects in " .. dir .. ": " .. tostring(err))
    nio.scheduler()
    while true do
      local name, kind = vim.uv.fs_scandir_next(scan)
      if not name then break end
      local path = vim.fs.joinpath(dir, name)
      if kind == "directory" and filter_dir(name, path) then
        local eligible = {}
        for _, adapter in ipairs(entry.adapters) do
          if not adapter.filter_dir or adapter.filter_dir(name, vim.fs.relpath(root, path), root) then
            eligible[#eligible + 1] = adapter
          end
        end
        if #eligible > 0 then directories[#directories + 1] = { path = path, adapters = eligible } end
      elseif kind == "file" then
        local path = vim.fs.joinpath(dir, name)
        for _, adapter in ipairs(entry.adapters) do
          nio.scheduler()
          if adapter.is_test_file(path) then
            nio.scheduler()
            local key = adapter.name .. ":" .. (adapter.root(path) or dir)
            if not tests[key] then tests[key] = path end
            break
          end
        end
      end
    end
  end
  local paths = vim.tbl_values(tests)
  table.sort(paths)
  return paths
end

function M.discover(root, refresh)
  root = norm(root)
  if scanning[root] or (scanned[root] and not refresh) then return end
  scanning[root] = true
  require("nio").run(function()
    local ok, err = xpcall(function()
      -- A file selects its language adapter; a directory can match an unrelated parent adapter.
      for _, path in ipairs(M.find_tests(root)) do client:get_position(path) end
      scanned[root] = true
    end, debug.traceback)
    scanning[root] = nil
    if not ok then vim.schedule(function() vim.notify(err, vim.log.levels.ERROR, { title = "Test discovery" }) end) end
  end)
end

-- A directory scan lists its files before it parses them, and results only match parsed tests: parse this
-- one now instead of waiting for its turn. Only parsed files have a range.
function M.parse(path, adapter)
  local file = client:get_position(path, { adapter = adapter })
  if file and not file:data().range then client:_update_positions(path, { adapter = adapter }) end
end

function M.directory_runs(path)
  local runs = {}
  local state = require("neotest").state
  for _, adapter in ipairs(state.adapter_ids()) do
    local tree = state.positions(adapter)
    if tree then
      -- Neotest may widen a nested project's tree to a parent folder; its adapter ID ("name:root")
      -- keeps the project's own root.
      local project = adapter:match(":(/.*)$")
      local node = project and vim.fs.relpath(path, project) and tree:get_key(project)
        or tree:get_key(path)
        or (vim.fs.relpath(path, tree:data().path) and tree or nil)
      if node then
        for _, position in node:iter() do
          if position.type == "test" then
            runs[#runs + 1] = { node:data().id, adapter = adapter }
            break
          end
        end
      end
    end
  end
  table.sort(runs, function(a, b) return a.adapter < b.adapter end)
  return runs
end

function M.run_directory(path, args, run)
  path = norm(path)
  if batches[path] then
    return vim.notify("Tests are already running for " .. path, vim.log.levels.WARN, { title = "Tests" })
  end
  local batch = { cancelled = false }
  batches[path] = batch
  return require("nio").run(function()
    local nio = require("nio")
    nio.scheduler()
    M.discover(path)
    while scanning[path] do
      nio.sleep(50)
      nio.scheduler()
    end
    if not scanned[path] then return end
    local runs = M.directory_runs(path)
    if #runs == 0 then
      return vim.notify("No unit tests discovered in " .. path, vim.log.levels.WARN, { title = "Tests" })
    end
    for _, selection in ipairs(runs) do
      if batch.cancelled then break end
      run(vim.tbl_extend("force", args, selection))
    end
  end, function(ok, err)
    batches[path] = nil
    if not ok then vim.schedule(function() vim.notify(err, vim.log.levels.ERROR, { title = "Tests" }) end) end
  end)
end

function M.stop_directory(path)
  path = norm(path)
  for root, batch in pairs(batches) do
    if vim.fs.relpath(path, root) then batch.cancelled = true end
  end
  require("nio").run(function()
    for _, selection in ipairs(M.directory_runs(path)) do
      local tree = client:get_position(selection[1], { adapter = selection.adapter })
      if tree then
        for _, position in tree:iter() do
          if position.type == "test" and client:is_running(position.id, { adapter = selection.adapter }) then
            client:stop(tree:get_key(position.id), { adapter = selection.adapter })
          end
        end
      end
    end
  end)
end

function M.attach_neotest(neotest)
  local run, run_last, stop = neotest.run.run, neotest.run.run_last, neotest.run.stop
  local last_directory
  neotest.run.run = function(args)
    local dir, sel = directory_arg(args)
    if dir then
      last_directory = vim.deepcopy(sel)
      return neotest.test_workspace.run_directory(dir, sel, run)
    end
    last_directory = nil
    return run(args)
  end
  neotest.run.run_last = function(args)
    if last_directory then return neotest.run.run(vim.tbl_extend("force", last_directory, args or {})) end
    return run_last(args)
  end
  neotest.run.stop = function(args)
    local dir = directory_arg(args)
    if dir then return neotest.test_workspace.stop_directory(dir) end
    return stop(args)
  end
  neotest.output_panel = neotest.test_output
  neotest.output.open = neotest.test_output.show
  neotest.run.attach = neotest.test_output.attach
end

return setmetatable(M, {
  __call = function(_, neotest_client)
    client = neotest_client
    -- Neotest registers an open test file it has no adapter for yet under the working directory. For Rust
    -- that races with the crate's own root, and its tests then run twice or not at all.
    local group = client._adapter_group
    local matching = group.adapters_matching_open_bufs
    group.adapters_matching_open_bufs = function(...)
      return vim.tbl_filter(function(adapter) return adapter.name ~= "rustaceanvim" end, matching(...))
    end
    return M
  end,
})
