-- Debugs a web application as one: its database containers, the .NET back end and the TypeScript front end
-- in a browser. Breakpoints work in C# and TypeScript at the same time.
local project = require("util.project")
local M = {}
local app -- the running application: { root, backend, server = vim.SystemObj, sessions = {} }
local chosen = {} -- root .. kind -> path, so a project with several back or front ends asks once

local function say(message, level)
  vim.notify(message, level or vim.log.levels.INFO, { title = "Debug", id = "debug_app", timeout = level and 10000 or 3000 })
end

-- Runs a function in a coroutine in which await(function(resume) ... end) waits for resume(...).
local function async(body)
  local co = coroutine.create(body)
  local function step(...)
    local ok, err = coroutine.resume(co, ...)
    if not ok then say(tostring(err):gsub("^.-:%d+: ", ""), vim.log.levels.ERROR) end
  end
  step()
end

local function await(start)
  local co = coroutine.running()
  local resumed
  start(function(...)
    local values = vim.F.pack_len(...)
    vim.schedule(function()
      if resumed then return end
      resumed = true
      local ok, err = coroutine.resume(co, vim.F.unpack_len(values))
      if not ok then say(tostring(err):gsub("^.-:%d+: ", ""), vim.log.levels.ERROR) end
    end)
  end)
  return coroutine.yield()
end

local function run(command, cwd)
  return await(function(resume)
    local ok, err = pcall(vim.system, command, { cwd = cwd, text = true, env = { DOTNET_CLI_UI_LANGUAGE = "en", DOTNET_NOLOGO = "1" } }, resume)
    if not ok then resume({ code = 127, stdout = "", stderr = tostring(err) }) end
  end)
end

-- One path out of several; the one nearest the current file first. Remembered for this session.
local function choose(root, kind, paths)
  if #paths < 2 then return paths[1] end
  local key = root .. "\n" .. kind
  if vim.tbl_contains(paths, chosen[key]) then return chosen[key] end
  local name = vim.api.nvim_buf_get_name(0)
  for _, path in ipairs(paths) do
    if vim.fs.relpath(vim.fs.dirname(path), name) then
      chosen[key] = path
      return path
    end
  end
  chosen[key] = await(function(resume)
    vim.ui.select(paths, { prompt = kind, format_item = function(path) return vim.fs.relpath(root, path) end }, resume)
  end)
  return chosen[key]
end

-- Back end ------------------------------------------------------------------------------------------------

function M.is_web(csproj) return project.read(csproj):find("Microsoft.NET.Sdk.Web", 1, true) ~= nil end

local function is_program(csproj)
  return M.is_web(csproj) or project.read(csproj):find("<OutputType>%s*W?i?n?[Ee]xe%s*<") ~= nil
    or project.read(csproj):find("Microsoft.NET.Sdk.Worker", 1, true) ~= nil
end

-- Environment, URLs and arguments of the profile `dotnet run` would use: the first one that starts the project.
function M.launch_settings(dir)
  local path = dir .. "/Properties/launchSettings.json"
  local profiles = project.json(path).profiles or {}
  local text, first, at = project.read(path), {}, math.huge
  for name, profile in pairs(profiles) do
    local found = text:find('"' .. vim.pesc(name) .. '"%s*:%s*{')
    if profile.commandName == "Project" and found and found < at then first, at = profile, found end
  end
  local env = vim.tbl_extend("force", { ASPNETCORE_ENVIRONMENT = "Development" }, first.environmentVariables or {})
  if first.applicationUrl then env.ASPNETCORE_URLS = first.applicationUrl end
  return env, vim.split(first.commandLineArgs or "", "%s+", { trimempty = true }), first.applicationUrl
end

-- "file(line,column): error CS1002: ; expected [project]" lines for the quickfix list.
function M.build_errors(output)
  local items, seen = {}, {}
  for line in output:gmatch("[^\r\n]+") do
    local file, row, col, code, text = line:match("^%s*(.-)%((%d+),(%d+)%): error (%w+): (.-)%s*%[[^%]]*%]%s*$")
    if file and not seen[line] then
      seen[line] = true
      items[#items + 1] = { filename = file, lnum = tonumber(row), col = tonumber(col), type = "E", text = code .. ": " .. text }
    end
  end
  return items
end

-- Builds and returns what to launch. Runs in async().
local function build(csproj)
  local name = vim.fn.fnamemodify(csproj, ":t:r")
  say("Building " .. name .. "…")
  local result = run({ "dotnet", "build", csproj, "-c", "Debug", "-v", "quiet", "-nologo", "-clp:NoSummary" }, vim.fs.dirname(csproj))
  local output = (result.stdout or "") .. (result.stderr or "")
  if result.code ~= 0 then
    local errors = M.build_errors(output)
    if #errors > 0 then
      vim.fn.setqflist({}, " ", { title = "dotnet build " .. name, items = errors })
      vim.cmd("botright copen | wincmd p")
      error(("%s does not build: %d errors in the quickfix list"):format(name, #errors), 0)
    end
    error(name .. " does not build:\n" .. vim.trim(output):sub(-600), 0)
  end
  local target = run({ "dotnet", "msbuild", csproj, "-nologo", "-getProperty:TargetPath", "-p:Configuration=Debug" }, vim.fs.dirname(csproj))
  local dll = vim.trim(target.stdout or "")
  assert(vim.uv.fs_stat(dll), "Cannot find the program built from " .. csproj)
  return dll
end

local function backend_config(csproj, dll)
  local dir = vim.fs.dirname(csproj)
  local env, args = M.launch_settings(dir)
  return {
    name = vim.fn.fnamemodify(csproj, ":t:r"), type = "coreclr", request = "launch",
    program = dll, args = args, cwd = dir, env = env, stopAtEntry = false, console = "internalConsole",
  }
end

-- For dap.configurations.cs: builds and starts the program of the current file, without asking for a DLL.
M.launch_project = setmetatable({ name = "Launch project", type = "coreclr", request = "launch" }, {
  __call = function()
    local dap_co = coroutine.running()
    async(function()
      local ok, config = pcall(function()
        local root = assert(project.current(), "No .NET project here")
        local all = vim.tbl_filter(is_program, project.files(root, { "*.csproj" }))
        local csproj = assert(choose(root, "Program", all), "No runnable .NET project in " .. root)
        return backend_config(csproj, build(csproj))
      end)
      if not ok then say(config, vim.log.levels.ERROR) end
      vim.schedule(function() coroutine.resume(dap_co, ok and config or require("dap").ABORT) end)
    end)
    return coroutine.yield()
  end,
})

-- Database ------------------------------------------------------------------------------------------------

-- Compose services that run a database, from `docker compose config --format json`.
function M.database_services(config)
  local names = {}
  for name, service in pairs(config.services or {}) do
    local image = (service.image or ""):lower()
    for _, word in ipairs({ "postgres", "postgis", "timescale", "mysql", "mariadb", "mssql", "azure%-sql", "sqlserver" }) do
      if image:find(word) then
        names[#names + 1] = name
        break
      end
    end
  end
  table.sort(names)
  return names
end

local function start_database(root)
  local file = project.files(root, { "*compose*.yml", "*compose*.yaml" })
  table.sort(file, function(a, b) return #a < #b end) -- compose.yaml before compose.override.yaml
  if not file[1] or vim.fn.executable("docker") ~= 1 then return end
  local dir = vim.fs.dirname(file[1])
  local config = run({ "docker", "compose", "config", "--format", "json" }, dir)
  local ok, decoded = pcall(vim.json.decode, config.stdout or "", { luanil = { object = true } })
  local services = config.code == 0 and ok and M.database_services(decoded) or {}
  if #services == 0 then return end
  say("Starting " .. table.concat(services, ", ") .. "…")
  local up = run(vim.list_extend({ "docker", "compose", "up", "-d", "--wait" }, services), dir)
  if up.code ~= 0 then error("The database did not start:\n" .. vim.trim(up.stderr .. up.stdout):sub(-600), 0) end
end

-- Front end -----------------------------------------------------------------------------------------------

-- The script that serves a package.json in development, nil when it is not a front end.
function M.frontend_script(package)
  local scripts = package.scripts or {}
  local deps = vim.tbl_extend("force", package.devDependencies or {}, package.dependencies or {})
  for _, name in ipairs({ "vite", "next", "@angular/core", "react-scripts", "@vue/cli-service", "nuxt", "astro", "parcel", "webpack-dev-server", "@sveltejs/kit" }) do
    if deps[name] then return scripts.dev and "dev" or scripts.start and "start" or scripts.serve and "serve" end
  end
end

-- The address a development server prints when it is ready.
function M.server_url(output)
  output = output:gsub("\27%[[%d;]*%a", "")
  local scheme, port, path = output:match("(https?)://localhost:(%d+)([%w%-%._/]*)")
  if not port then scheme, port, path = output:match("(https?)://127%.0%.0%.1:(%d+)([%w%-%._/]*)") end
  return port and scheme .. "://localhost:" .. port .. path or nil
end

local function package_manager(dir)
  for _, kind in ipairs({ { "pnpm-lock.yaml", "pnpm" }, { "yarn.lock", "yarn" }, { "bun.lock", "bun" }, { "bun.lockb", "bun" } }) do
    if vim.fs.root(dir, kind[1]) then return kind[2] end
  end
  return "npm"
end

local function start_frontend(package)
  local dir = vim.fs.dirname(package)
  local script = M.frontend_script(project.json(package))
  assert(vim.fs.root(dir, "node_modules"), "Run " .. package_manager(dir) .. " install in " .. dir .. " first")
  say("Starting the front end…")
  local output = ""
  return await(function(resume)
    local function collect(_, data)
      if not data then return end
      output = output .. data
      local url = M.server_url(output)
      if url then resume(url) end
      vim.schedule(function() require("dap.repl").append(vim.trim((data:gsub("\27%[[%d;]*%a", ""))), "$") end)
    end
    local this = app
    this.server = vim.system({ package_manager(dir), "run", script }, { cwd = dir, detach = true, stdout = collect, stderr = collect, env = { BROWSER = "none" } },
      function(result) resume(nil, ("The front end stopped (exit code %d):\n%s"):format(result.code, vim.trim(output):sub(-600))) end)
  end)
end

function M.browser()
  for _, name in ipairs({ "google-chrome-stable", "google-chrome", "chromium", "chromium-browser", "microsoft-edge-stable", "microsoft-edge", "brave" }) do
    local path = vim.fn.exepath(name)
    if path ~= "" then return path end
  end
  for _, path in ipairs({ "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge" }) do
    if vim.uv.fs_stat(path) then return path end
  end
end

local function browser_config(url, dir)
  return {
    name = "Browser", type = "pwa-chrome", request = "launch", url = url, webRoot = dir, sourceMaps = true,
    runtimeExecutable = assert(M.browser(), "Install Chromium, Chrome or Edge to debug the front end"),
    skipFiles = { "<node_internals>/**", "**/node_modules/**" },
  }
end

-- Application ---------------------------------------------------------------------------------------------

-- Waits until something listens on the port of a URL, or the back end has ended.
local function wait_for(url, alive)
  local port = tonumber(url:match(":(%d+)"))
  while port and alive() do
    local open = await(function(resume)
      local tcp = assert(vim.uv.new_tcp())
      tcp:connect("127.0.0.1", port, function(err)
        tcp:close()
        resume(err == nil)
      end)
    end)
    if open then return end
    await(function(resume) vim.defer_fn(resume, 150) end)
  end
end

local function root_session(name)
  for _, session in pairs(require("dap").sessions()) do
    if session.config.name == name then return session end
  end
end

function M.stop()
  local this = app
  app = nil
  require("dap").terminate({ all = true, hierarchy = true })
  if this and this.server and not this.server:is_closing() then
    pcall(vim.uv.kill, -this.server.pid, "sigterm") -- the script and the server it started
  end
end

local function start_backend(csproj)
  local dap = require("dap")
  local config = backend_config(csproj, build(csproj))
  if app.has_frontend then config.env.ASPNETCORE_HOSTINGSTARTUPASSEMBLIES = nil end -- SpaProxy starts a second front end
  local old = root_session(config.name)
  if old then
    old:disconnect({ terminateDebuggee = true }) -- dap.terminate would end the current session, maybe the browser's
    for _ = 1, 50 do
      if not root_session(config.name) then break end
      await(function(resume) vim.defer_fn(resume, 50) end)
    end
  end
  dap.run(config, { new = true })
  return config
end

-- Starts everything, or rebuilds and restarts the back end of what is running.
function M.start()
  async(function()
    local root = assert(project.current(), "No project here")
    local ok, err = pcall(function()
      local csproj = choose(root, "Back end", vim.tbl_filter(M.is_web, project.files(root, { "*.csproj" })))
      if app and app.root == root and csproj then
        start_backend(csproj)
        return say("Back end rebuilt and restarted")
      end
      if app then M.stop() end
      local package = choose(root, "Front end", vim.tbl_filter(function(path) return M.frontend_script(project.json(path)) end,
        project.files(root, { "*package.json" })))
      assert(csproj or package, "No .NET Core web project or TypeScript front end in " .. root)
      app = { root = root, has_frontend = package ~= nil }
      local this = app
      vim.cmd("silent! wall")
      if csproj then start_database(root) end
      local config = csproj and start_backend(csproj)
      local url = config and (config.env.ASPNETCORE_URLS or ""):match("http://[^;]+") or config and config.env.ASPNETCORE_URLS
      if package then
        local problem
        local page
        page, problem = start_frontend(package)
        assert(page, problem)
        if url then wait_for(url, function() return app == this and root_session(config.name) ~= nil end) end
        if app ~= this then return end
        require("dap").run(browser_config(page, vim.fs.dirname(package)), { new = true })
        url = page
      end
      say("Running: " .. (url or root))
    end)
    if not ok then
      M.stop()
      error(err, 0)
    end
  end)
end

function M.setup()
  local dap, dapui = require("dap"), require("dapui")
  dap.listeners.after.event_initialized["dapui_config"] = function() dapui.open() end
  local function ended(session)
    -- Closing the browser ends the application; the panels close with the last session.
    if app and session.config.name == "Browser" and not session.parent then M.stop() end
    vim.defer_fn(function()
      if vim.tbl_isempty(dap.sessions()) then
        dapui.close()
        if app and not app.has_frontend then app = nil end
      end
    end, 100)
  end
  dap.listeners.before.event_terminated["dapui_config"] = ended
  dap.listeners.before.event_exited["dapui_config"] = ended
  vim.api.nvim_create_autocmd("VimLeavePre", { group = vim.api.nvim_create_augroup("debug_app", { clear = true }), callback = function() if app then M.stop() end end })
end

return M
