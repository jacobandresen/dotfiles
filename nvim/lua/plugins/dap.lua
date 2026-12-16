-- Adapters/configurations for C/C++/Rust (codelldb), C# (netcoredbg) and
-- JS/TS (js-debug). Rust targets can also be built & debugged directly via
-- rustaceanvim (`:RustLsp debuggables` / `<leader>dD`).
local mason = vim.fn.stdpath("data") .. "/mason"

local function evaluate()
  local mode = vim.fn.mode()
  if not mode:match("^[vV\22]") then
    return require("dapui").eval(nil, { enter = true })
  end
  local expr = table.concat(vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = mode }), "\n")
  vim.cmd("normal! \27")
  if expr ~= "" then require("dapui").eval(expr, { enter = true }) end
end

local function add_watch()
  vim.ui.input({ prompt = "Add watch: ", default = vim.fn.expand("<cword>") }, function(value)
    if value and value ~= "" then require("dapui").elements.watches.add(value) end
  end)
end

local function launch_program(name, adapter, prompt, dir)
  return {
    name = name,
    type = adapter,
    request = "launch",
    program = function()
      local ok, path = pcall(vim.fn.input, { prompt = prompt, default = vim.fn.getcwd() .. dir, completion = "file", cancelreturn = "" })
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

return {
  {
    "mfussenegger/nvim-dap",
    dependencies = {
      { "rcarriga/nvim-dap-ui", dependencies = { "nvim-neotest/nvim-nio" } },
    },
    keys = {
      { "<F4>",   function() require("dap").run_to_cursor() end,         desc = "Run to Cursor" },
      { "<S-F4>", evaluate, desc = "Evaluate", mode = { "n", "v" } },
      { "<F5>",   function() require("dap").toggle_breakpoint() end,     desc = "Toggle Breakpoint" },
      { "<S-F5>", function() require("dap").terminate() end,             desc = "Stop" },
      { "<F7>",   function() require("dap").step_into() end,             desc = "Step Into" },
      { "<S-F7>", add_watch, desc = "Add Watch" },
      { "<F8>",   function() require("dap").step_over() end,             desc = "Step Over" },
      { "<S-F8>", function() require("dap").step_out() end,              desc = "Step Out" },
      { "<S-F9>", function() require("dap").continue() end,              desc = "Start / Continue" },

      -- Breakpoints
      { "<leader>db", function() require("dap").toggle_breakpoint() end, desc = "Toggle Breakpoint" },
      { "<leader>dB", function() require("dap").set_breakpoint(vim.fn.input("Condition: ")) end, desc = "Conditional Breakpoint" },
      { "<leader>dl", function() require("dap").set_breakpoint(nil, nil, vim.fn.input("Log: ")) end, desc = "Logpoint" },
      { "<leader>dC", function() require("dap").clear_breakpoints() end, desc = "Clear Breakpoints" },

      -- Session / UI
      { "<leader>dr", function() require("dap").restart() end,          desc = "Restart" },
      { "<leader>du", function() require("dapui").toggle() end,         desc = "Toggle UI" },
      { "<leader>ds", function() require("dapui").float_element("stacks", { enter = true }) end, desc = "Call Stack" },
      { "<leader>de", evaluate, desc = "Eval", mode = { "n", "v" } },
      { "<leader>dR", function() require("dap").repl.open() end,        desc = "REPL" },
    },
    config = function()
      local dap, dapui, pick_process = require("dap"), require("dapui"), require("dap.utils").pick_process
      dapui.setup()

      dap.listeners.after.event_initialized["dapui_config"] = function() dapui.open() end
      dap.listeners.before.event_terminated["dapui_config"] = function() dapui.close() end
      dap.listeners.before.event_exited["dapui_config"] = function() dapui.close() end

      -- C / C++ / Rust (codelldb)
      dap.adapters.codelldb = {
        type = "server",
        port = "${port}",
        executable = { command = mason .. "/bin/codelldb", args = { "--port", "${port}" } },
      }
      local lldb_attach = { name = "Attach to process", type = "codelldb", request = "attach", pid = pick_process, cwd = "${workspaceFolder}" }
      dap.configurations.c = { launch_program("Launch", "codelldb", "Executable: ", "/"), lldb_attach }
      dap.configurations.cpp = dap.configurations.c
      dap.configurations.rust = {
        launch_program("Launch binary", "codelldb", "Executable: ", "/target/debug/"),
        launch_program("Launch binary (release)", "codelldb", "Executable: ", "/target/release/"),
        lldb_attach,
      }

      -- C# (netcoredbg directly, replacing nvim-dap-cs)
      dap.adapters.coreclr = {
        type = "executable",
        command = mason .. "/bin/netcoredbg",
        args = { "--interpreter=vscode" },
      }
      dap.configurations.cs = {
        launch_program("Launch", "coreclr", "Path to dll: ", "/bin/Debug/"),
        { name = "Attach to process", type = "coreclr", request = "attach", processId = pick_process },
      }

      -- JS / TS (js-debug)
      for _, adapter in ipairs({ "pwa-node", "pwa-chrome" }) do
        dap.adapters[adapter] = {
          type = "server",
          host = "localhost",
          port = "${port}",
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
