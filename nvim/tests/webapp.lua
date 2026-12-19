-- Web applications: .NET requirements, launch settings, build errors, front ends and project databases.
vim.opt.rtp:prepend(vim.fn.getcwd() .. "/nvim")
local dotnet, debug_app, db = require("util.dotnet"), require("util.debug_app"), require("util.project_db")
local typescript = require("util.typescript")
local dir = vim.uv.fs_realpath(vim.fn.fnamemodify(vim.fn.tempname(), ":h")) .. "/shop"
local function write(name, text)
  vim.fn.mkdir(vim.fs.dirname(dir .. "/" .. name), "p")
  vim.fn.writefile(vim.split(text, "\n"), dir .. "/" .. name)
  return dir .. "/" .. name
end
local function eq(want, got, what)
  assert(vim.deep_equal(want, got), (what or "") .. ": wanted " .. vim.inspect(want) .. ", got " .. vim.inspect(got))
end

-- .NET requirements
local function csproj(name, framework, sdk)
  return write(name, ('<Project Sdk="%s"><PropertyGroup><TargetFramework>%s</TargetFramework><UserSecretsId>shop-test</UserSecretsId></PropertyGroup></Project>')
    :format(sdk or "Microsoft.NET.Sdk", framework))
end
local api = csproj("api/Shop.Api.csproj", "net10.0", "Microsoft.NET.Sdk.Web")
local core = csproj("core/Shop.Core.csproj", "net10.0")
local base = dir .. "/dotnet"
local function installed(...)
  local sdks, runtimes = "", ""
  for _, version in ipairs({ ... }) do
    sdks = sdks .. version .. " [" .. base .. "/sdk]\n"
    runtimes = runtimes .. ("Microsoft.NETCore.App %s [x]\nMicrosoft.AspNetCore.App %s [x]\n"):format(version, version)
  end
  return dotnet.parse_installed(sdks, runtimes)
end
local function shorts(wanted, have, err)
  local problems, notes = dotnet.compare(wanted, have, err, "2026-12-19")
  for _, problem in ipairs(problems) do assert(problem.fix ~= "" and problem.detail ~= "") end
  return vim.tbl_map(function(problem) return problem.short end, problems), notes
end
local wanted = dotnet.parse_projects({ api, core })
eq({ "10.0" }, vim.tbl_keys(wanted))
eq(true, wanted["10.0"].web)
eq({ "web targeting pack missing" }, (shorts(wanted, installed("10.0.1"))), "No targeting pack")
vim.fn.mkdir(base .. "/packs/Microsoft.AspNetCore.App.Ref", "p")
eq({}, (shorts(wanted, installed("10.0.1"))), "All installed")
eq({ "SDK missing" }, (shorts(wanted, installed())), "Nothing installed")
eq({ ".NET 10.0 needed" }, (shorts(wanted, installed("9.0.3"))), "SDK too old")
eq({ "SDK 11.0.100 needed" }, (shorts(wanted, installed("10.0.1"), "Requested SDK version: 11.0.100\n")), "global.json")
local old = dotnet.parse_projects({ csproj("old/Old.csproj", "net8.0") })
local problems, notes = shorts(old, installed("10.0.1"))
eq({ "8.0 runtime missing" }, problems, "Runtime")
assert(#notes == 1 and notes[1]:find("out of support since 2026-11-10", 1, true), vim.inspect(notes))
eq({ "3.1", "9.0" }, (function()
  local names = vim.tbl_keys(dotnet.parse_projects({ write("m/M.csproj", "<TargetFrameworks>netcoreapp3.1;net9.0-windows;net48</TargetFrameworks>") }))
  table.sort(names)
  return names
end)(), "Several frameworks")

-- Back end
write("api/Properties/launchSettings.json", '\239\187\191{ "profiles": { "IIS": { "commandName": "IISExpress" },\n'
  .. '"http": { "commandName": "Project", "applicationUrl": "http://localhost:5047", "commandLineArgs": "--seed 1", "environmentVariables": { "X": "1" } },\n'
  .. '"https": { "commandName": "Project", "applicationUrl": "https://localhost:7220" } } }')
local env, args = debug_app.launch_settings(dir .. "/api")
eq({ ASPNETCORE_ENVIRONMENT = "Development", ASPNETCORE_URLS = "http://localhost:5047", X = "1" }, env)
eq({ "--seed", "1" }, args)
eq({ ASPNETCORE_ENVIRONMENT = "Development" }, (debug_app.launch_settings(dir .. "/core")))
assert(debug_app.is_web(api) and not debug_app.is_web(core))
local line = "/shop/api/Program.cs(5,13): error CS1002: ; expected [/shop/api/Shop.Api.csproj]"
eq({ { filename = "/shop/api/Program.cs", lnum = 5, col = 13, type = "E", text = "CS1002: ; expected" } },
  debug_app.build_errors("  " .. line .. "\r\n  " .. line .. "\nBuild FAILED."))
eq({ "db", "sql" }, debug_app.database_services({ services = {
  db = { image = "postgres:17-alpine" }, sql = { image = "mcr.microsoft.com/mssql/server:2022-latest" }, mail = { image = "mailpit" }, api = { build = {} },
} }))

-- Front end
eq("dev", debug_app.frontend_script({ scripts = { dev = "vite" }, devDependencies = { vite = "8" } }))
eq("start", debug_app.frontend_script({ scripts = { start = "ng serve" }, dependencies = { ["@angular/core"] = "21" } }))
eq(nil, debug_app.frontend_script({ scripts = { dev = "tsx watch" }, devDependencies = { typescript = "7" } }), "Not a front end")
eq("http://localhost:5173/", debug_app.server_url("  \27[32m➜\27[39m  Local:   \27[36mhttp://localhost:\27[1m5173\27[22m/\27[39m\n"))
eq("http://localhost:3000", debug_app.server_url("- Local:  http://127.0.0.1:3000\n"))
eq(nil, debug_app.server_url("compiling…"))
write("web/node_modules/typescript/package.json", '{ "version": "7.0.2" }')
write("old/node_modules/typescript/package.json", '{ "version": "5.9.3" }')
eq({ true, false, false }, { typescript.is_native(dir .. "/web/src/main.ts"), typescript.is_native(dir .. "/old/main.ts"), typescript.is_native(dir .. "/x.js") })

-- Databases
local urls = {
  ["Host=localhost;Port=5433;Username=shop;Password=s3cret@x;Database=shop"] = "postgresql://shop:s3cret%40x@localhost:5433/shop",
  ["Server=tcp:localhost,1433;Database=Shop;User Id=sa;Password=P=ss;TrustServerCertificate=True"] = "sqlserver://sa:P%3Dss@localhost:1433/Shop?trustServerCertificate=true",
  ["Data Source=.;Initial Catalog=Shop;Integrated Security=True"] = "sqlserver://localhost/Shop",
  ["Server=localhost;Port=3306;Database=shop;Uid=root;Pwd=x"] = "mysql://root:x@localhost:3306/shop",
  ["Data Source=shop.db"] = "sqlite:" .. dir .. "/shop.db",
  ["postgresql://a@b/c"] = "postgresql://a@b/c",
  ["redis:6379"] = false,
}
for connection, url in pairs(urls) do eq(url or nil, db.url(connection, dir), connection) end
write("api/appsettings.json", '{ "ConnectionStrings": { "Shop": "Host=prod;Database=shop" } }')
write("api/appsettings.Development.json", '{ /* local */ "ConnectionStrings": { "Shop": "Host=localhost;Database=shop" } }')
write(".env", "A=1\nDATABASE_URL=\"postgres://u:p@localhost/web\"")
vim.fn.system({ "git", "-C", dir, "init", "-q" })
eq({ ["shop Shop"] = "postgresql://localhost/shop", ["shop .env"] = "postgresql://u:p@localhost/web" }, db.find(dir), "Development settings win")
-- The statement at the cursor, with semicolons inside strings, comments and function bodies
do
  local range = require("util.db").statement_range
  local lines = vim.split("-- people\nselect *\nwhere x = 'a;\nb';\n\nselect 1; -- one\ncreate function f() as $$\nreturn 1;\n$$ language sql;\n/* note;\n*/\ndelete from b\nwhere id = 2\n", "\n")
  for line, want in pairs({ [1] = { 2, 4 }, [3] = { 2, 4 }, [6] = { 6, 6 }, [8] = { 7, 9 }, [12] = { 10, 13 } }) do
    local got = { range(lines, line) }
    assert(vim.deep_equal(got, want), ("line %d: %s"):format(line, vim.inspect(got)))
  end
  assert(range({ "", "-- nothing" }, 1) == nil)
end
print("PASS: .NET requirements, launch settings, build errors, front ends and project databases")
