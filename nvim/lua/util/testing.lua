-- Neotest adapter wrappers (Vitest, Jest, Playwright, Rust) and nested subproject discovery.
local project = require("util.project")
local M = {}
local client
local scanned, scanning = {}, {}

local excluded = {
  node_modules = true, bin = true, obj = true, dist = true, build = true,
  target = true, coverage = true, ["test-results"] = true, __pycache__ = true,
  venv = true, integration = true,
}

function M.discovery_filter_dir(name, path)
  if name == "build" and path and path:match("%f[%w]tests?/build$") then return true end
  return not excluded[name:lower()] and not name:match("^%.") and not name:lower():match("integrationtests$")
end

function M.filter_dir(name, path)
  return name:lower() ~= "e2e" and M.discovery_filter_dir(name, path)
end

local function node_config(root, runner)
  for _, ext in ipairs({ "ts", "js", "mts", "mjs", "cts", "cjs" }) do
    local path = vim.fs.joinpath(root, runner .. ".config." .. ext)
    if vim.uv.fs_stat(path) then return path end
  end
end

local function find_up(path, visit)
  local stat = vim.uv.fs_stat(path)
  local dir = stat and stat.type == "directory" and path or vim.fs.dirname(path)
  while dir do
    local found = visit(dir)
    if found then return found end
    local parent = vim.fs.dirname(dir)
    if parent == dir or vim.uv.fs_stat(vim.fs.joinpath(dir, ".git")) then return end
    dir = parent
  end
end

function M.node_root(path, runner)
  local package_root
  return find_up(path, function(dir)
    if node_config(dir, runner) then return dir end
    local manifest = vim.fs.joinpath(dir, "package.json")
    if not package_root and vim.uv.fs_stat(manifest) then
      local pkg = project.json(manifest)
      if (pkg.dependencies or {})[runner] or (pkg.devDependencies or {})[runner] or pkg[runner] then
        package_root = dir
      end
    end
  end) or package_root
end

function M.playwright_root(path)
  return find_up(path, function(dir) return node_config(dir, "playwright") and dir end)
end

function M.node_binary(root, runner)
  local binary = find_up(root, function(dir)
    local path = vim.fs.joinpath(dir, "node_modules", ".bin", runner)
    return vim.fn.executable(path) == 1 and path
  end) or vim.fn.exepath(runner)
  assert(binary ~= "", "Install " .. runner .. " dependencies in " .. root .. " before running tests")
  return binary
end

function M.node_adapter(runner)
  local function root(path) return M.node_root(path, runner) end
  local function config(path)
    local dir = assert(root(path), "No " .. runner .. " project for " .. path)
    return node_config(dir, runner) or (runner == "vitest" and node_config(dir, "vite") or nil)
  end
  local cmd_opt = runner == "vitest" and "vitestCommand" or "jestCommand"
  local opts = runner == "vitest" and { cwd = root, vitestConfigFile = config } or { cwd = root, jestConfigFile = config }
  opts[cmd_opt] = runner
  local adapter = require("neotest-" .. runner)(opts)
  adapter.name = runner == "vitest" and "Vitest" or "Jest"
  adapter.root = root
  adapter.filter_dir = M.filter_dir
  adapter.is_test_file = function(path)
    if not path then return false end
    local ext = path:match("%.([^.]+)$")
    if not vim.tbl_contains({ "js", "jsx", "ts", "tsx", "mjs", "cjs", "mts", "cts" }, ext) then return false end
    if not (path:match("[./]__tests__/") or path:match("%.test%.[^.]+$") or path:match("%.spec%.[^.]+$")) then
      return false
    end
    local proj = root(path)
    if not proj then return false end
    for part in vim.gsplit(vim.fs.relpath(proj, path), "/", { plain = true, trimempty = true }) do
      if not M.filter_dir(part) then return false end
    end
    return not require("util.node_test").is_test_file(path)
  end
  local build_spec = adapter.build_spec
  adapter.build_spec = function(args)
    if args[cmd_opt] then return build_spec(args) end
    local dir = assert(root(args.tree:data().path), "No " .. runner .. " project for this test")
    local binary = M.node_binary(dir, runner)
    local spec = build_spec(args)
    if spec then
      spec.command[1] = binary
      if type(spec.strategy) == "table" and spec.strategy.runtimeExecutable then
        spec.strategy.runtimeExecutable = binary
      end
    end
    return spec
  end
  return adapter
end

function M.playwright_adapter()
  local function current_root()
    return assert(M.playwright_root(vim.api.nvim_buf_get_name(0)) or M.playwright_root(vim.fn.getcwd()),
      "No Playwright project for the current buffer")
  end
  local adapter = require("neotest-playwright").adapter({
    options = {
      persist_project_selection = true,
      get_playwright_binary = function() return M.node_binary(current_root(), "playwright") end,
      get_playwright_config = function() return node_config(current_root(), "playwright") end,
      get_cwd = current_root,
      filter_dir = M.discovery_filter_dir,
    },
  })
  adapter.name = "Playwright"
  adapter.root = M.playwright_root
  local is_test_file = adapter.is_test_file
  adapter.is_test_file = function(path)
    return path ~= nil and M.playwright_root(path) ~= nil and is_test_file(path)
  end
  adapter.discover_positions = function(path)
    return require("neotest.lib").treesitter.parse_positions(path, [[
      (call_expression
        function: (member_expression) @func_name (#eq? @func_name "test.describe")
        arguments: (arguments
          (string (string_fragment) @namespace.name)) @namespace.definition)
      (call_expression
        function: (identifier) @func_name (#eq? @func_name "test")
        arguments: (arguments
          (string (string_fragment) @test.name)) @test.definition)
      (call_expression
        function: (member_expression) @func_name
          (#any-of? @func_name "test.only" "test.fixme" "test.skip")
        arguments: (arguments
          (string (string_fragment) @test.name)) @test.definition)
    ]], { nested_tests = true, position_id = "require('neotest-playwright.discover')._position_id" })
  end
  adapter.build_spec = function(args)
    local pos = args.tree:data()
    local root = assert(M.playwright_root(pos.path), "No Playwright project for " .. pos.path)
    local options = adapter.options
    local filter = pos.path
    if pos.type ~= "dir" and pos.type ~= "file" then
      local range = pos.range or args.tree:closest_value_for("range")
      filter = filter .. ":" .. (range[1] + 1)
    end
    local command_options = vim.tbl_extend("force",
      require("neotest-playwright.preset-options").COMMAND_PRESETS[options.preset], {
        bin = M.node_binary(root, "playwright"),
        config = node_config(root, "playwright"),
        projects = pos.project_id and { pos.project_id } or options.projects,
        testFilter = filter,
      })
    local extra_args = vim.list_extend(vim.deepcopy(args.extra_args or {}), options.extra_args or {})
    local results_path = require("neotest.async").fn.tempname() .. ".json"
    return {
      command = require("neotest-playwright.build-command").buildCommand(command_options, extra_args),
      cwd = root,
      context = { results_path = results_path, file = pos.path },
      env = vim.tbl_extend("force", { PLAYWRIGHT_JSON_OUTPUT_NAME = results_path }, options.env),
    }
  end
  return adapter
end

function M.rust_adapter()
  local adapter = require("rustaceanvim.neotest")
  local discover = adapter.discover_positions
  local ra = require("rustaceanvim.rust_analyzer")
  local get_client = ra.get_client_for_file
  ra.get_client_for_file = function(path, method)
    local server = get_client(path, method)
    if server then return server end
    for _, candidate in ipairs(ra.get_active_rustaceanvim_clients(nil, { method = method })) do
      for _, folder in ipairs(candidate.workspace_folders or {}) do
        if vim.fs.relpath(vim.uri_to_fname(folder.uri), path) then return candidate end
      end
    end
  end
  local ready, changed = {}, {}
  local method = "experimental/serverStatus"
  local handlers = (vim.lsp.config["rust-analyzer"] or {}).handlers or {}
  local status = handlers[method] or require("rustaceanvim.server_status").handler
  local function on_status(err, result, context, opts)
    if result then
      local id = context.client_id
      if ready[id] ~= result.quiescent then changed[id] = vim.uv.hrtime() end
      ready[id] = result.quiescent
    end
    status(err, result, context, opts)
  end
  vim.lsp.config("rust-analyzer", { handlers = { [method] = on_status } })
  local function watch(server)
    if server and not changed[server.id] then
      changed[server.id] = vim.uv.hrtime()
      server.handlers[method] = on_status
    end
  end
  local roots = {}
  return vim.tbl_extend("force", adapter, {
    filter_dir = M.filter_dir,
    build_spec = function(args)
      local spec = adapter.build_spec(args)
      if spec and spec.command then
        spec.command = vim.tbl_map(function(arg) return arg == "--nocapture" and "--show-output" or arg end, spec.command)
      end
      return spec
    end,
    root = function(path)
      local crate = vim.fs.root(path, { "Cargo.toml", "rust-project.json" })
      if not crate then return end
      roots[crate] = roots[crate] or adapter.root(path)
      return roots[crate]
    end,
    discover_positions = function(path)
      local nio = require("nio")
      nio.scheduler()
      local source = project.read(path)
      local function no_tests()
        local file = { id = path, path = path, type = "file", name = vim.fs.basename(path), range = { 0, 0, 0, 0 } }
        return require("neotest.types").Tree.from_list({ file }, function(position) return position.id end)
      end
      if not source:lower():find("test", 1, true) and not source:find("```", 1, true) then return no_tests() end
      local server = ra.get_client_for_file(path, "experimental/runnables")
      local starting = not server or not server.initialized or ready[server.id] == false
      if not server then
        for _, candidate in ipairs(ra.get_active_rustaceanvim_clients()) do ready[candidate.id] = false end
        local buf = vim.fn.bufadd(path)
        vim.fn.bufload(buf)
        vim.bo[buf].filetype = "rust"
        require("rustaceanvim.lsp").start(buf)
      end
      local deadline = vim.uv.hrtime() + 300 * 1e9
      repeat
        nio.scheduler()
        server = ra.get_client_for_file(path, "experimental/runnables")
        watch(server)
        if server and server.initialized and (not starting or ready[server.id]) then break end
        assert(vim.uv.hrtime() < deadline, "Rust test discovery timed out waiting for rust-analyzer: " .. path)
        nio.sleep(100)
      until false
      local has_tests = source:find("#%[[%w_:]*test[%](]") ~= nil
      deadline = vim.uv.hrtime() + 30 * 1e9
      while true do
        local ok, tree = pcall(discover, path)
        if ok and tree and #tree:children() > 0 then return tree end
        nio.scheduler()
        local settled = ready[server.id] ~= false and vim.uv.hrtime() - changed[server.id] > 5 * 1e9
        if not has_tests or settled or vim.uv.hrtime() > deadline then return ok and tree or no_tests() end
        nio.sleep(250)
      end
    end,
  })
end

-- Discovers one representative test file per nested subproject so monorepo roots populate the summary tree.
function M.find_tests(root)
  local nio = require("nio")
  local adapters = require("neotest.config").adapters
  local directories, tests = { { path = root, adapters = adapters } }, {}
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
      if kind == "directory" and M.discovery_filter_dir(name, path) then
        local eligible = {}
        for _, adapter in ipairs(entry.adapters) do
          if not adapter.filter_dir or adapter.filter_dir(name, vim.fs.relpath(root, path), root) then
            eligible[#eligible + 1] = adapter
          end
        end
        if #eligible > 0 then directories[#directories + 1] = { path = path, adapters = eligible } end
      elseif kind == "file" then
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

function M.discover(root)
  root = vim.fs.normalize(vim.fn.fnamemodify(root or vim.fn.getcwd(), ":p"))
  if not client or scanning[root] or scanned[root] then return end
  scanning[root] = true
  require("nio").run(function()
    local ok, err = xpcall(function()
      for _, path in ipairs(M.find_tests(root)) do client:get_position(path) end
      scanned[root] = true
    end, debug.traceback)
    scanning[root] = nil
    if not ok then vim.schedule(function() vim.notify(err, vim.log.levels.ERROR, { title = "Test discovery" }) end) end
  end)
end

function M.open_summary()
  vim.cmd("topleft vsplit")
  local win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_width(win, math.max(24, math.min(38, math.floor(vim.o.columns * 0.26))))
  vim.wo[win].winfixwidth = true
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].foldcolumn = "0"
  vim.wo[win].winbar = "%#Title# Tests %*%=%#Comment#? help %*"
  vim.wo[win].winhighlight = "Normal:NormalFloat,NormalNC:NormalFloat,WinBar:NormalFloat,WinBarNC:NormalFloat"
  return win
end

function M.toggle_summary()
  local neotest = require("neotest")
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "neotest-summary" then
      return neotest.summary.close()
    end
  end
  if package.loaded.snacks then
    for _, p in ipairs(Snacks.picker.get({ source = "explorer" })) do p:close() end
  end
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_get_config(win).relative == "" and vim.bo[vim.api.nvim_win_get_buf(win)].buftype ~= "nofile" then
      vim.api.nvim_set_current_win(win)
      break
    end
  end
  neotest.summary.open()
  M.discover()
end

local function file_adapter(path)
  local neotest = require("neotest")
  return path ~= "" and vim.iter(neotest.state.adapter_ids()):find(function(id)
    local tree = neotest.state.positions(id)
    return tree and tree:get_key(path) ~= nil
  end) or nil
end

function M.run(target, strategy)
  local neotest = require("neotest")
  local path = vim.api.nvim_buf_get_name(0)
  require("nio").run(function()
    if client then client:get_adapters() end
    local adapter = file_adapter(path)
    if client and adapter and vim.uv.fs_stat(path) then
      local file = client:get_position(path, { adapter = adapter })
      if file and not file:data().range then client:_update_positions(path, { adapter = adapter }) end
    end
    require("nio").scheduler()
    neotest.run.run({ target, adapter = adapter, strategy = strategy })
  end)
end

function M.stop()
  if not client then return end
  require("nio").run(function()
    for _, id in ipairs(require("neotest").state.adapter_ids()) do
      local tree = require("neotest").state.positions(id)
      if tree then
        for _, pos in tree:iter() do
          if client:is_running(pos.id, { adapter = id }) then
            client:stop(tree:get_key(pos.id), { adapter = id })
          end
        end
      end
    end
  end)
end

function M.output()
  require("neotest").output.open({
    enter = true,
    auto_close = true,
    adapter = file_adapter(vim.api.nvim_buf_get_name(0)),
  })
end

function M.consumer(neotest_client)
  client = neotest_client
  local group = client._adapter_group
  local matching = group.adapters_matching_open_bufs
  group.adapters_matching_open_bufs = function(...)
    return vim.tbl_filter(function(adapter) return adapter.name ~= "rustaceanvim" end, matching(...))
  end
  return {}
end

return M
