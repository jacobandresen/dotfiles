-- Project utilities: MSBuild error parsing, TypeScript 7 vs vtsls routing, and project database discovery.
vim.opt.rtp:prepend(vim.fn.getcwd() .. "/nvim")
local project, db = require("util.project"), require("util.db")
local dir = vim.fn.tempname() .. "/shop"
local function write(name, text)
  vim.fn.mkdir(vim.fs.dirname(dir .. "/" .. name), "p")
  vim.fn.writefile(vim.split(text, "\n"), dir .. "/" .. name)
  return dir .. "/" .. name
end
local function eq(want, got, what)
  assert(vim.deep_equal(want, got), (what or "") .. ": wanted " .. vim.inspect(want) .. ", got " .. vim.inspect(got))
end

-- MSBuild quickfix error parsing
local line = "/shop/api/Program.cs(5,13): error CS1002: ; expected [/shop/api/Shop.Api.csproj]"
eq({ { filename = "/shop/api/Program.cs", lnum = 5, col = 13, type = "E", text = "CS1002: ; expected" } },
  project.dotnet_errors("  " .. line .. "\r\n  " .. line .. "\nBuild FAILED."))

-- TypeScript 7 (tsc) vs older TypeScript / JS (vtsls) routing in plugins/lsp.lua
local lsp_opts = { servers = {} }
for _, spec in ipairs(dofile("nvim/lua/plugins/lsp.lua")) do
  if spec[1] == "neovim/nvim-lspconfig" then spec.opts(nil, lsp_opts) end
end
write("web/node_modules/typescript/package.json", '{ "version": "7.0.2" }')
write("web/package.json", "{}")
write("old/node_modules/typescript/package.json", '{ "version": "5.9.3" }')
write("old/package.json", "{}")
local function matches(server, file)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, file)
  local matched = false
  lsp_opts.servers[server].root_dir(buf, function() matched = true end)
  vim.api.nvim_buf_delete(buf, { force = true })
  return matched
end
eq({ true, false }, { matches("tsc", dir .. "/web/src/main.ts"), matches("vtsls", dir .. "/web/src/main.ts") }, "TS 7 uses tsc")
eq({ false, true }, { matches("tsc", dir .. "/old/main.ts"), matches("vtsls", dir .. "/old/main.ts") }, "TS 5 uses vtsls")

-- Project database discovery & ADO.NET connection string conversion
write("api/Shop.Api.csproj", '<Project Sdk="Microsoft.NET.Sdk.Web"><PropertyGroup><TargetFramework>net10.0</TargetFramework></PropertyGroup></Project>')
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
write(".env", 'A=1\nDATABASE_URL="postgres://u:p@localhost/web"')
vim.fn.system({ "git", "-C", dir, "init", "-q" })
eq({ ["shop Shop"] = "postgresql://localhost/shop", ["shop .env"] = "postgresql://u:p@localhost/web" }, db.find(dir), "Development settings win")

vim.fn.delete(vim.fs.dirname(dir), "rf")
print("PASS: MSBuild errors, TypeScript LSP routing, and project database discovery")
