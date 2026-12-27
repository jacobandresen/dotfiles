-- Unified DAP setup for C/C++/Rust (codelldb), C# (netcoredbg), and JS/TS (js-debug).
local mason = vim.fn.stdpath("data") .. "/mason"
local project = require("util.project")

local function browser()
  for _, name in ipairs({
    "google-chrome-stable", "google-chrome", "chromium", "chromium-browser",
    "microsoft-edge-stable", "microsoft-edge", "brave",
  }) do
    local path = vim.fn.exepath(name)
    if path ~= "" then return path end
  end
  for _, path in ipairs({
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
    "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
  }) do
    if vim.uv.fs_stat(path) then return path end
  end
end

local function launch_program(name, adapter, prompt, dir)
  return {
    name = name,
    type = adapter,
    request = "launch",
    program = function()
      local ok, path = pcall(vim.fn.input, {
        prompt = prompt,
        default = vim.fn.getcwd() .. dir,
        completion = "file",
        cancelreturn = "",
      })
      if not ok then
        if not tostring(path):match("Vim:Interrupt") then
          vim.notify("Cannot select debug target: " .. tostring(path), vim.log.levels.ERROR)
        end
        return require("dap").ABORT
      end
      if path == "" then return require("dap").ABORT end
      path = vim.fn.fnamemodify(vim.fn.expand(path), ":p")
      if vim.fn.filereadable(path) ~= 1 then
        vim.notify("Debug target is not a readable file: " .. path, vim.log.levels.WARN)
        return require("dap").ABORT
      end
      return path
    end,
    cwd = "${workspaceFolder}",
    stopOnEntry = false,
  }
end

local function is_dotnet_program(csproj)
  local text = project.read(csproj)
  return text:find("Microsoft.NET.Sdk.Web", 1, true) ~= nil
    or text:find("Microsoft.NET.Sdk.Worker", 1, true) ~= nil
    or text:find("<OutputType>%s*W?i?n?[Ee]xe%s*<") ~= nil
end

local function launch_settings(dir)
  local path = dir .. "/Properties/launchSettings.json"
  local profiles = project.json(path).profiles or {}
  local text, first, at = project.read(path), {}, math.huge
  for name, profile in pairs(profiles) do
    local found = text:find('"' .. vim.pesc(name) .. '"%s*:%s*{')
    if profile.commandName == "Project" and found and found < at then first, at = profile, found end
  end
  local env = vim.tbl_extend("force", { ASPNETCORE_ENVIRONMENT = "Development" }, first.environmentVariables or {})
  if first.applicationUrl then env.ASPNETCORE_URLS = first.applicationUrl end
  return env, vim.split(first.commandLineArgs or "", "%s+", { trimempty = true })
end

local launch_dotnet = setmetatable({ name = "Launch project", type = "coreclr", request = "launch" }, {
  __call = function()
    local co = coroutine.running()
    local function resume(val) vim.schedule(function() coroutine.resume(co, val) end) end
    local function fail(msg)
      vim.notify(msg, vim.log.levels.ERROR, { title = "Debug" })
      resume(require("dap").ABORT)
    end
    local root = project.current()
    if not root then return fail("No .NET project here") end
    local candidates = vim.tbl_filter(is_dotnet_program, project.files(root, { "*.csproj" }))
    if #candidates == 0 then return fail("No runnable .NET project in " .. root) end

    local function build_and_run(csproj)
      if not csproj then return resume(require("dap").ABORT) end
      local dir = vim.fs.dirname(csproj)
      local name = vim.fn.fnamemodify(csproj, ":t:r")
      local env = { DOTNET_CLI_UI_LANGUAGE = "en", DOTNET_NOLOGO = "1" }
      vim.notify("Building " .. name .. "…", vim.log.levels.INFO, { title = "Debug" })
      vim.system({ "dotnet", "build", csproj, "-c", "Debug", "-v", "quiet", "-nologo", "-clp:NoSummary" }, { cwd = dir, text = true, env = env }, function(res)
        vim.schedule(function()
          local output = (res.stdout or "") .. (res.stderr or "")
          if res.code ~= 0 then
            local errors = project.dotnet_errors(output)
            if #errors > 0 then
              vim.fn.setqflist({}, " ", { title = "dotnet build " .. name, items = errors })
              vim.cmd("botright copen | wincmd p")
              return fail(("%s failed to build (%d errors in quickfix)"):format(name, #errors))
            end
            return fail(name .. " failed to build:\n" .. vim.trim(output):sub(-600))
          end
          vim.system({ "dotnet", "msbuild", csproj, "-nologo", "-getProperty:TargetPath", "-p:Configuration=Debug" }, { cwd = dir, text = true, env = env }, function(target)
            vim.schedule(function()
              local dll = vim.trim(target.stdout or "")
              if not vim.uv.fs_stat(dll) then return fail("Cannot find built target for " .. csproj) end
              local run_env, args = launch_settings(dir)
              resume({
                name = name, type = "coreclr", request = "launch",
                program = dll, args = args, cwd = dir, env = run_env,
                stopAtEntry = false, console = "internalConsole",
              })
            end)
          end)
        end)
      end)
    end

    local buf_name = vim.api.nvim_buf_get_name(0)
    for _, path in ipairs(candidates) do
      if vim.fs.relpath(vim.fs.dirname(path), buf_name) then
        build_and_run(path)
        return coroutine.yield()
      end
    end
    if #candidates == 1 then
      build_and_run(candidates[1])
    else
      vim.ui.select(candidates, {
        prompt = "Launch .NET project",
        format_item = function(p) return vim.fs.relpath(root, p) end,
      }, build_and_run)
    end
    return coroutine.yield()
  end,
})

local function start_or_continue()
  local dap = require("dap")
  if not dap.session() and vim.bo.filetype == "rust" and vim.fn.exists(":RustLsp") == 2 then
    return vim.cmd.RustLsp("debuggables")
  end
  dap.continue()
end

return {
  {
    "mfussenegger/nvim-dap",
    dependencies = {
      { "rcarriga/nvim-dap-ui", dependencies = { "nvim-neotest/nvim-nio" } },
    },
    keys = {
      { "<leader>db", function() require("dap").toggle_breakpoint() end, desc = "Toggle Breakpoint" },
      { "<leader>dB", function() require("dap").set_breakpoint(vim.fn.input("Condition: ")) end, desc = "Conditional Breakpoint" },
      { "<leader>dc", start_or_continue, desc = "Start / Continue" },
      { "<leader>dC", function() require("dap").run_to_cursor() end, desc = "Run to Cursor" },
      { "<leader>di", function() require("dap").step_into() end, desc = "Step Into" },
      { "<leader>do", function() require("dap").step_over() end, desc = "Step Over" },
      { "<leader>dO", function() require("dap").step_out() end, desc = "Step Out" },
      { "<leader>dt", function() require("dap").terminate({ all = true, hierarchy = true }) end, desc = "Terminate" },
      { "<leader>dr", function() require("dap").restart() end, desc = "Restart" },
      { "<leader>de", function() require("dapui").eval(nil, { enter = true }) end, mode = { "n", "x" }, desc = "Evaluate" },
      { "<leader>du", function() require("dapui").toggle() end, desc = "Toggle Debug UI" },
      { "<leader>dR", function() require("dap").repl.toggle() end, desc = "Toggle REPL" },
    },
    config = function()
      local dap, dapui = require("dap"), require("dapui")
      local pick_process = require("dap.utils").pick_process
      dapui.setup()

      dap.listeners.after.event_initialized.dapui_config = function() dapui.open() end
      local function close_when_idle()
        vim.defer_fn(function()
          if vim.tbl_isempty(dap.sessions()) then dapui.close() end
        end, 100)
      end
      dap.listeners.before.event_terminated.dapui_config = close_when_idle
      dap.listeners.before.event_exited.dapui_config = close_when_idle

      -- C / C++ / Rust (codelldb)
      dap.adapters.codelldb = {
        type = "server",
        port = "${port}",
        executable = { command = mason .. "/bin/codelldb", args = { "--port", "${port}" } },
      }
      local lldb_attach = { name = "Attach to process", type = "codelldb", request = "attach", pid = pick_process, cwd = "${workspaceFolder}" }
      dap.configurations.c = { launch_program("Launch", "codelldb", "Executable: ", "/"), lldb_attach }
      dap.configurations.cpp = dap.configurations.c
      dap.configurations.rust = { lldb_attach }

      -- C# (netcoredbg)
      dap.adapters.coreclr = {
        type = "executable",
        command = mason .. "/bin/netcoredbg",
        args = { "--interpreter=vscode" },
      }
      dap.configurations.cs = {
        launch_dotnet,
        { name = "Attach to process", type = "coreclr", request = "attach", processId = pick_process },
      }

      -- JS / TS (js-debug)
      for _, adapter in ipairs({ "pwa-node", "pwa-chrome" }) do
        dap.adapters[adapter] = {
          type = "server",
          host = "localhost",
          port = "${port}",
          options = { initialize_timeout_sec = 20 },
          executable = {
            command = "node",
            args = { mason .. "/packages/js-debug-adapter/js-debug/src/dapDebugServer.js", "${port}" },
          },
        }
      end
      local js_config = {
        {
          name = "Launch file",
          type = "pwa-node",
          request = "launch",
          program = "${file}",
          cwd = "${workspaceFolder}",
          sourceMaps = true,
          resolveSourceMapLocations = { "${workspaceFolder}/**", "!**/node_modules/**" },
        },
        {
          name = "Attach",
          type = "pwa-node",
          request = "attach",
          processId = pick_process,
          cwd = "${workspaceFolder}",
          sourceMaps = true,
        },
        {
          name = "Launch Chrome",
          type = "pwa-chrome",
          request = "launch",
          url = function() return vim.fn.input("URL: ", "http://localhost:3000") end,
          runtimeExecutable = browser,
          webRoot = "${workspaceFolder}",
          sourceMaps = true,
        },
      }
      for _, lang in ipairs({ "javascript", "typescript", "javascriptreact", "typescriptreact" }) do
        dap.configurations[lang] = js_config
      end
    end,
  },
}
