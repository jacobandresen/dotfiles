-- Says when a project needs another .NET than this machine has: a notification when the project is opened
-- and a note in the statusline until it is solved. `:Dotnet` shows the details.
local M = {}
local read = require("util.project").read
local reports = {} -- project root -> { problems, notes, text }

-- Support ended or ends here: https://dotnet.microsoft.com/platform/support/policy
local support_ends = {
  ["2.1"] = "2021-08-21", ["3.1"] = "2022-12-13",
  ["5.0"] = "2022-05-10", ["6.0"] = "2024-11-12", ["7.0"] = "2024-05-14", ["8.0"] = "2026-11-10",
  ["9.0"] = "2026-11-10", ["10.0"] = "2028-11-14", ["11.0"] = "2028-11-14",
}

M.root = require("util.project").root

local function newer(a, b) return vim.version.gt(vim.version.parse(a), vim.version.parse(b)) end

-- "dotnet --list-sdks" and "--list-runtimes" as { sdks = {"10.0.1"}, runtimes = { [name] = {"10.0.1"} }, base = dir }
function M.parse_installed(sdks, runtimes)
  local found = { sdks = {}, runtimes = {} }
  for version, dir in sdks:gmatch("(%d[%w%.%-]+) %[([^%]\n]+)%]") do
    found.sdks[#found.sdks + 1] = version
    found.base = vim.fs.dirname(dir)
  end
  for name, version in runtimes:gmatch("(Microsoft%.[%w%.]+) (%d[%w%.%-]+) %[") do
    found.runtimes[name] = found.runtimes[name] or {}
    table.insert(found.runtimes[name], version)
  end
  return found
end

-- What the project files ask for: { ["10.0"] = { web = true, files = {...} } }
function M.parse_projects(files)
  local wanted = {}
  local shared -- a Directory.Build.props sets the framework for projects that name none
  local function add(text, file, web)
    for list in text:gmatch("<TargetFrameworks?>%s*([^<]+)") do
      for version in list:gsub("netcoreapp", "net"):gmatch("net(%d+%.%d+)") do
        local entry = wanted[version] or { files = {}, web_files = {} }
        wanted[version] = entry
        entry.web = entry.web or web
        table.insert(entry.files, file)
        if web then table.insert(entry.web_files, file) end
      end
    end
  end
  for _, file in ipairs(files) do
    local text = read(file)
    local web = text:find("Microsoft.NET.Sdk.Web", 1, true) ~= nil or text:find('FrameworkReference Include="Microsoft.AspNetCore.App"', 1, true) ~= nil
    if file:match("%.props$") then shared = (shared or "") .. text end
    add(text, file, web)
    if web and not text:find("<TargetFramework") then wanted.web = true end
  end
  if wanted.web then
    wanted.web = nil
    for _, entry in pairs(wanted) do entry.web = entry.web or shared ~= nil end
  end
  return wanted
end

-- The command that installs a package of this .NET version here, or where to download it.
local function install_hint(version, package)
  if vim.fn.executable("pacman") == 1 then
    for _, name in ipairs({ package, package .. "-" .. version }) do
      local info = vim.system({ "pacman", "-Si", name }, { text = true, env = { LC_ALL = "C" } }):wait()
      if info.code == 0 and (info.stdout:match("Version%s*: (%S+)") or ""):find(version .. ".", 1, true) == 1 then
        return "sudo pacman -Syu " .. name
      end
    end
  end
  return "https://dotnet.microsoft.com/download/dotnet/" .. version
end

-- Compares; sdk_error is what `dotnet --version` says in the project when global.json cannot be met.
function M.compare(wanted, installed, sdk_error, today)
  local problems, notes = {}, {}
  local newest
  for _, version in ipairs(installed.sdks) do
    if not newest or newer(version, newest) then newest = version end
  end
  local function problem(short, detail, fix) problems[#problems + 1] = { short = short, detail = detail, fix = fix } end
  if not newest then
    problem("SDK missing", "No .NET SDK is installed.", install_hint("10.0", "dotnet-sdk"))
    return problems, notes
  end
  if sdk_error then
    local version = sdk_error:match("[Rr]equested SDK version: (%S+)") or "?"
    problem("SDK " .. version .. " needed", ("global.json asks for SDK %s; installed: %s."):format(version, table.concat(installed.sdks, ", ")),
      "https://dotnet.microsoft.com/download/dotnet/" .. (version:match("^%d+%.%d+") or ""))
  end
  local versions = vim.tbl_keys(wanted)
  table.sort(versions, function(a, b) return newer(b, a) end)
  for _, version in ipairs(versions) do
    local major = tonumber(version:match("^%d+"))
    local entry = wanted[version]
    local where = vim.fs.basename(entry.files[1]) .. (#entry.files > 1 and (" and %d more"):format(#entry.files - 1) or "")
    if major > vim.version.parse(newest).major then
      problem(".NET " .. version .. " needed", ("%s targets .NET %s; the newest SDK here is %s."):format(where, version, newest),
        install_hint(version, "dotnet-sdk"))
    else
      local missing = {}
      for _, runtime in ipairs({ "Microsoft.NETCore.App", entry.web and "Microsoft.AspNetCore.App" or nil }) do
        if not vim.iter(installed.runtimes[runtime] or {}):any(function(v) return vim.startswith(v, version .. ".") end) then
          missing[#missing + 1] = runtime == "Microsoft.NETCore.App" and ".NET" or "ASP.NET Core"
        end
      end
      if #missing > 0 then
        problem(version .. " runtime missing", ("%s targets .NET %s, which builds but cannot run, test or debug: the %s runtime %s is not installed.")
          :format(where, version, table.concat(missing, " and "), version), install_hint(version, "aspnet-runtime"))
      end
      -- Some Linux distributions package the ASP.NET reference assemblies apart from the SDK of that version.
      if entry.web and major == vim.version.parse(newest).major and installed.base
        and not vim.uv.fs_stat(installed.base .. "/packs/Microsoft.AspNetCore.App.Ref") then
        problem("web targeting pack missing", vim.fs.basename(entry.web_files[1] or entry.files[1]) .. " cannot be built: the .NET Core web (ASP.NET Core) targeting pack is not installed.",
          install_hint(version, "aspnet-targeting-pack"))
      end
    end
    local ends = support_ends[version]
    if ends and ends < today then
      notes[#notes + 1] = (".NET %s (%s) is out of support since %s: consider updating TargetFramework."):format(version, where, ends)
    end
  end
  return problems, notes
end

local function run(command, cwd, done)
  local ok = pcall(vim.system, command, { cwd = cwd, text = true, timeout = 20000, env = { DOTNET_CLI_UI_LANGUAGE = "en", DOTNET_NOLOGO = "1" } }, done)
  if not ok then done({ code = 127, stdout = "", stderr = "" }) end
end

-- Runs several commands at once; done gets their results in order, on the main loop.
local function gather(cwd, commands, done)
  local results, left = {}, #commands
  for i, command in ipairs(commands) do
    run(command, cwd, function(result)
      results[i] = result
      left = left - 1
      if left == 0 then vim.schedule(function() done(results) end) end
    end)
  end
end

function M.check(root, done)
  gather(root, { { "git", "ls-files", "-co", "--exclude-standard", "--", "*.csproj", "*Directory.Build.props", "*global.json" } }, function(listed)
    local files, global = {}, false
    local names = listed[1].code == 0 and vim.split(listed[1].stdout, "\n", { trimempty = true })
      or vim.fn.globpath(root, "*.csproj", false, true)
    for _, name in ipairs(names) do
      local path = name:sub(1, 1) == "/" and name or vim.fs.joinpath(root, name)
      if name:match("global%.json$") then global = global or path else files[#files + 1] = path end
    end
    if #files == 0 and not global then
      reports[root] = nil
      return done and done(nil)
    end
    local sdk_dir = global and vim.fs.dirname(global) or root
    gather(sdk_dir, { { "dotnet", "--list-sdks" }, { "dotnet", "--list-runtimes" }, { "dotnet", "--version" } }, function(result)
      local installed = M.parse_installed(result[1].stdout or "", result[2].stdout or "")
      local wanted = M.parse_projects(files)
      local failed = global and result[3].code ~= 0 and (result[3].stdout or "") .. (result[3].stderr or "") or nil
      local problems, notes = M.compare(wanted, installed, failed, os.date("%Y-%m-%d"))
      local report = { root = root, problems = problems, notes = notes, wanted = wanted, installed = installed }
      reports[root] = report
      if done then done(report) end
      vim.cmd.redrawstatus()
    end)
  end)
end

function M.describe(report)
  local lines = {}
  for _, problem in ipairs(report.problems) do
    lines[#lines + 1] = problem.detail .. "\n  Fix: " .. problem.fix
  end
  vim.list_extend(lines, report.notes)
  return table.concat(lines, "\n")
end

local function notify(report)
  if report and #report.problems > 0 then
    vim.notify(M.describe(report), vim.log.levels.WARN, { title = ".NET: " .. vim.fs.basename(report.root), timeout = 15000 })
  end
end

-- The first problem of the current buffer's project; nothing when all is well.
function M.statusline()
  local report = reports[vim.b.dotnet_root or M.cwd_root or ""]
  if not report then return "" end
  if report.problems[1] then return "󰪮 " .. report.problems[1].short end
  return report.notes[1] and vim.b.dotnet_root and "󰪮 " .. report.notes[1]:match("^%.NET %S+") .. " out of support" or ""
end

function M.is_problem()
  local report = reports[vim.b.dotnet_root or M.cwd_root or ""]
  return report ~= nil and #report.problems > 0
end

function M.show()
  local root = M.root(vim.api.nvim_buf_get_name(0)) or M.root(vim.fn.getcwd()) or vim.fn.getcwd()
  M.check(root, function(report)
    if not report then return vim.notify("No .NET project in " .. root, vim.log.levels.INFO, { title = ".NET" }) end
    local targets = vim.tbl_keys(report.wanted)
    table.sort(targets, function(a, b) return newer(b, a) end)
    local summary = ("Targets: %s\nSDKs: %s\nRuntimes: %s"):format(
      #targets > 0 and table.concat(targets, ", ") or "-", table.concat(report.installed.sdks, ", "),
      table.concat(report.installed.runtimes["Microsoft.NETCore.App"] or {}, ", "))
    local details = M.describe(report)
    vim.notify(summary .. "\n" .. (details ~= "" and details or "Everything this project needs is installed."),
      #report.problems > 0 and vim.log.levels.WARN or vim.log.levels.INFO, { title = ".NET: " .. vim.fs.basename(root) })
  end)
end

function M.setup()
  local group = vim.api.nvim_create_augroup("dotnet_check", { clear = true })
  local seen = {}
  local function visit(root)
    if root and not seen[root] then
      seen[root] = true
      M.check(root, notify)
    end
  end
  M.cwd_root = M.root(vim.fn.getcwd())
  visit(M.cwd_root)
  local function attach(buf)
    local root = M.root(vim.api.nvim_buf_get_name(buf))
    vim.b[buf].dotnet_root = root
    visit(root)
  end
  vim.api.nvim_create_autocmd("FileType", { group = group, pattern = { "cs", "razor" }, callback = function(ev) attach(ev.buf) end })
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[buf].filetype == "cs" then attach(buf) end
  end
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    pattern = { "*.csproj", "Directory.Build.props", "global.json" },
    callback = function(ev)
      local root = M.root(ev.match)
      if root then M.check(root, notify) end
    end,
  })
  -- Back from installing it: the note goes away by itself.
  vim.api.nvim_create_autocmd("FocusGained", {
    group = group,
    callback = function()
      for root, report in pairs(reports) do
        if #report.problems > 0 then M.check(root) end
      end
    end,
  })
  vim.api.nvim_create_user_command("Dotnet", M.show, { desc = "What .NET this project needs and what is installed" })
end

return M
