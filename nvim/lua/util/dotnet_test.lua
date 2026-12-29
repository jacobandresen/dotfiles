-- Neotest adapter for .NET: xUnit, NUnit and MSTest through `dotnet test`, with results from its TRX report.
local project = require("util.project")
local M = { name = ".NET" }

-- Attributes that make a method a test, also written as FactAttribute or Xunit.Fact.
local attributes = {
  Fact = true, Theory = true, SkippableFact = true, SkippableTheory = true, -- xUnit
  Test = true, TestCase = true, TestCaseSource = true, -- NUnit
  TestMethod = true, DataTestMethod = true, -- MSTest
}

function M.filter_dir(...) return require("util.testing").filter_dir(...) end

local function csproj_of(path)
  local dir = vim.fs.root(path, function(name) return name:match("%.csproj$") ~= nil end)
  local name = dir and vim.iter(vim.fs.dir(dir)):find(function(name) return name:match("%.csproj$") ~= nil end)
  return name and vim.fs.joinpath(dir, name)
end

function M.root(path)
  return vim.fs.root(path, function(name) return name:match("%.slnx?$") ~= nil end)
    or vim.fs.root(path, function(name) return name:match("%.csproj$") ~= nil end)
end

function M.is_test_file(path)
  if not path or not path:match("%.cs$") then return false end
  for name in project.read(path):gmatch("%[%s*([%w_%.]+)") do
    if attributes[name:match("[^.]+$"):gsub("Attribute$", "")] then return true end
  end
  return false
end

-- The name the test platform uses: Namespace.Outer+Inner
local function type_name(node, source)
  local types, namespaces = {}, {}
  local file_scoped
  while node do
    local kind = node:type()
    local name = node:field("name")[1]
    if kind == "class_declaration" or kind == "record_declaration" or kind == "struct_declaration" then
      table.insert(types, 1, vim.treesitter.get_node_text(name, source))
    elseif kind == "namespace_declaration" then
      table.insert(namespaces, 1, vim.treesitter.get_node_text(name, source))
    elseif kind == "compilation_unit" then
      for child in node:iter_children() do
        if child:type() == "file_scoped_namespace_declaration" then
          file_scoped = vim.treesitter.get_node_text(child:field("name")[1], source)
        end
      end
    end
    node = node:parent()
  end
  if file_scoped then table.insert(namespaces, 1, file_scoped) end
  local class = table.concat(types, "+")
  return #namespaces > 0 and table.concat(namespaces, ".") .. "." .. class or class
end

function M.build_position(path, source, captured)
  local method = captured["test.definition"]
  local definition = method or captured["namespace.definition"]
  local cases
  if method then
    local is_test = false
    cases = false
    for child in method:iter_children() do
      if child:type() == "attribute_list" then
        for attribute in child:iter_children() do
          local name = attribute:type() == "attribute" and vim.treesitter.get_node_text(attribute:field("name")[1], source)
          name = name and name:match("[^.]+$"):gsub("Attribute$", "")
          if attributes[name] then is_test = true end
          if name == "TestCase" or name == "TestCaseSource" then cases = true end -- NUnit adds their arguments to the name
        end
      end
    end
    if not is_test then return end
  end
  local name = vim.treesitter.get_node_text(captured[method and "test.name" or "namespace.name"], source)
  local full = type_name(method and method:parent() or definition, source)
  return {
    type = method and "test" or "namespace", path = path, name = name, range = { definition:range() },
    full_name = method and full .. "." .. name or full, cases = cases,
  }
end

function M.use_parser() vim.treesitter.language.register("c_sharp", "cs") end

function M.discover_positions(path)
  local subprocess = require("neotest.lib").subprocess
  M.use_parser()
  if subprocess.enabled() then subprocess.call("require('util.dotnet_test').use_parser", {}) end
  return require("neotest.lib").treesitter.parse_positions(path, [[
    (class_declaration name: (identifier) @namespace.name) @namespace.definition
    (record_declaration name: (identifier) @namespace.name) @namespace.definition
    (method_declaration (attribute_list) name: (identifier) @test.name) @test.definition
  ]], { nested_namespaces = true, build_position = "require('util.dotnet_test').build_position" })
end

-- Filters for the selection: everything below a directory that holds the whole project needs none.
local function filters(tree, csproj, xunit_v3)
  local selected = tree:data()
  if selected.type == "dir" and vim.fs.relpath(selected.path, vim.fs.dirname(csproj)) then return {} end
  if selected.type == "test" then
    local name = selected.full_name
    if xunit_v3 then return { "--filter-method", name } end
    return { "--filter", "FullyQualifiedName" .. (selected.cases and "~" or "=") .. name }
  end
  local classes, seen = {}, {}
  for _, position in tree:iter() do
    if position.type == "test" and csproj_of(position.path) == csproj then
      local class = position.full_name:match("^(.*)%.")
      if not seen[class] then
        seen[class] = true
        classes[#classes + 1] = class
      end
    end
  end
  table.sort(classes)
  if xunit_v3 then
    return vim.iter(classes):map(function(class) return { "--filter-class", class } end):flatten():totable()
  end
  return { "--filter", table.concat(vim.tbl_map(function(class) return "FullyQualifiedName~" .. class .. "." end, classes), "|") }
end

-- The process ID of a running descendant of Neovim, by program name (Linux keeps 15 characters).
-- nvim_get_proc_children() misses processes that another thread than the main one started, as dotnet does.
function M.descendant(name, processes, root)
  local parents, found = {}, {}
  for pid, parent, program in processes:gmatch("(%d+)%s+(%d+)%s+([^\n]+)") do
    parents[pid] = parent
    if vim.fs.basename(vim.trim(program)):sub(1, 15) == name:sub(1, 15) then found[#found + 1] = pid end
  end
  for _, pid in ipairs(found) do
    local parent = parents[pid]
    while parent and parent ~= tostring(root) do parent = parents[parent] end
    if parent then return tonumber(pid) end
  end
end

local function attach(pid, cwd)
  local dap = require("dap")
  dap.listeners.after.event_stopped.dotnet_test = function(session, stopped)
    if session.config.name ~= "Test" then return end
    dap.listeners.after.event_stopped.dotnet_test = nil
    if stopped.reason ~= "breakpoint" then dap.continue() end
  end
  dap.run({ name = "Test", type = "coreclr", request = "attach", processId = pid, cwd = cwd })
end

-- Runs the tests with a host that waits for a debugger, and attaches to it. VSTest prints the process ID;
-- Microsoft.Testing.Platform hides it. The host pauses once attached, which is none of the user's breakpoints.
local function debug_strategy(spec)
  spec.strategy = vim.tbl_extend("keep", spec.strategy or {}, require("neotest.config").strategies.integrated)
  local nio = require("nio")
  local process = require("neotest.client.strategies.integrated")(spec)
  if spec.context.program then
    nio.run(function()
      local pid
      while not pid and not process.is_complete() do
        nio.sleep(200)
        local ps = nio.wrap(function(done) vim.system({ "ps", "-A", "-o", "pid=,ppid=,comm=" }, { text = true }, done) end, 1)()
        nio.scheduler()
        pid = M.descendant(spec.context.program, ps.stdout or "", vim.fn.getpid())
      end
      if pid then
        nio.sleep(500) -- the runtime needs a moment before it can be debugged
        nio.scheduler()
        attach(pid, spec.cwd)
      end
    end)
    return process
  end
  nio.run(function()
    local text, next_chunk = "", process.output_stream()
    local chunk = next_chunk()
    while chunk do
      text = text .. chunk
      local pid = text:match("Process Id: (%d+)")
      if pid then
        nio.scheduler()
        return attach(tonumber(pid), spec.cwd)
      end
      chunk = next_chunk()
    end
  end)
  return process
end

function M.build_spec(args)
  local projects = {}
  for _, position in args.tree:iter() do
    if position.type == "test" then
      projects[assert(csproj_of(position.path), "No C# project for " .. position.path)] = true
    end
  end
  local specs = {}
  for csproj in vim.spairs(projects) do
    local dir = vim.fs.dirname(csproj)
    local global = vim.fs.root(dir, "global.json")
    local platform = global and (project.json(global .. "/global.json").test or {}).runner == "Microsoft.Testing.Platform"
    local xunit_v3 = platform and project.read(csproj):find("xunit.v3", 1, true) ~= nil
    local results = vim.fn.tempname() .. ".trx"
    local command = { "dotnet", "test" }
    if platform then
      vim.list_extend(command, { "--project", csproj, xunit_v3 and "--report-xunit-trx" or "--report-trx",
        xunit_v3 and "--report-xunit-trx-filename" or "--report-trx-filename", vim.fs.basename(results), "--no-ansi" })
    else
      vim.list_extend(command, { csproj, "--nologo", "--logger", "trx;LogFileName=" .. vim.fs.basename(results) })
    end
    vim.list_extend(command, { "--results-directory", vim.fs.dirname(results) })
    vim.list_extend(command, filters(args.tree, csproj, xunit_v3))
    vim.list_extend(command, args.extra_args or {})
    local debugging = args.strategy == "dap"
    specs[#specs + 1] = {
      command = command,
      cwd = dir,
      context = { results = results, program = platform and (project.read(csproj):match("<AssemblyName>%s*(.-)%s*</") or vim.fs.basename(csproj):gsub("%.csproj$", "")) or nil },
      env = { DOTNET_CLI_UI_LANGUAGE = "en", MSBUILDTERMINALLOGGER = "off", VSTEST_HOST_DEBUG = debugging and "1" or nil, TESTINGPLATFORM_WAIT_ATTACH_DEBUGGER = debugging and "1" or nil },
      strategy = debugging and debug_strategy or nil,
    }
  end
  return #specs > 0 and specs or nil
end

local function list(value) return value == nil and {} or vim.islist(value) and value or { value } end

-- Neotest results from a TRX report.
function M.parse(trx, tree)
  local ids, names, results = {}, {}, {}
  for _, position in tree:iter() do
    if position.full_name and position.type == "test" then ids[position.full_name] = position end
  end
  local run = require("neotest.lib").xml.parse(trx).TestRun or {}
  for _, test in ipairs(list((run.TestDefinitions or {}).UnitTest)) do
    local method = test.TestMethod._attr
    names[test._attr.id] = method.className:match("^[^,]+") .. "." .. method.name:match("^[^(]+"):match("[^.]+$")
  end
  for _, test in ipairs(list((run.Results or {}).UnitTestResult)) do
    local position = ids[names[test._attr.testId] or ""]
    local status = ({ Passed = "passed", Failed = "failed" })[test._attr.outcome] or "skipped"
    local seen = position and results[position.id]
    -- Cases of one parameterized method share a position: one failure fails it.
    if position and not (seen and (seen.status == "failed" or status == "skipped")) then
      local info = type(test.Output) == "table" and test.Output.ErrorInfo or {}
      local message, stack = info.Message, info.StackTrace
      local errors
      if status == "failed" then
        local line = type(stack) == "string" and stack:match(vim.pesc(position.path) .. ":line (%d+)")
        errors = { { message = message or "Failed", line = line and tonumber(line) - 1 or position.range[1] } }
      end
      results[position.id] = {
        status = status,
        errors = errors,
        short = ("%s: %s"):format(test._attr.testName, status) .. (errors and "\n" .. (message or "") .. "\n" .. (stack or "") or ""),
      }
    end
  end
  return results
end

function M.results(spec, process, tree)
  require("nio").scheduler()
  local trx = project.read(spec.context.results)
  if trx ~= "" then return M.parse(trx, tree) end
  -- No report: the project did not build, or nothing matched.
  local output = project.read(process.output)
  local errors = project.dotnet_errors(output)
  if #errors > 0 then vim.fn.setqflist({}, " ", { title = "dotnet test", items = errors }) end
  return { [tree:data().id] = {
    status = "failed",
    output = process.output,
    short = #errors > 0 and ("%d build errors, see :copen"):format(#errors) or nil,
  } }
end

return M
