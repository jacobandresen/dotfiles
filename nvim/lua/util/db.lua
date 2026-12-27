-- Database helpers: project DB auto-discovery (appsettings*.json, user secrets, .env)
-- and unified SQL execution through Dadbod UI (retaining bind parameters and history).
local project = require("util.project")
local M = {}

local sql = { sql = true, mysql = true, plsql = true }
local clients = { postgresql = "psql", sqlserver = "sqlcmd", mysql = "mysql", sqlite = "sqlite3" }

local function encode(text)
  return (text:gsub("[^%w%-%._~]", function(c) return ("%%%02X"):format(c:byte()) end))
end

-- Converts an ADO.NET connection string or URI into a Dadbod URL.
function M.url(connection, dir)
  if connection:match("^%a[%w+]*://") then return connection end
  local value = {}
  for key, quoted, plain in (connection .. ";"):gmatch("%s*([^=;]+)=%s*\"?([^\";]*)\"?([^;]*);") do
    value[key:lower():gsub("%s+", "")] = vim.trim(quoted .. plain)
  end
  local function first(...)
    for _, key in ipairs({ ... }) do
      if value[key] and value[key] ~= "" then return value[key] end
    end
  end
  local source = first("datasource", "filename")
  if source and not first("initialcatalog", "userid", "uid", "user", "integratedsecurity", "trusted_connection", "database")
    and (source:match("%.%a%w*$") or source:match("^[%./~]")) then
    return "sqlite:" .. vim.fs.normalize(source:sub(1, 1) == "/" and source or vim.fs.joinpath(dir, source))
  end
  local host = first("host", "server", "datasource", "address")
  if not host then return end
  local user, password = first("username", "userid", "uid", "user"), first("password", "pwd")
  local database, port = first("database", "initialcatalog"), first("port")
  local kind
  if value.host then
    kind = "postgresql"
  elseif port == "3306" or (value.sslmode and value.server) then
    kind = "mysql"
  elseif port == "5432" then
    kind = "postgresql"
  else
    kind = "sqlserver"
    host = host:gsub("^tcp:", "")
    host, port = host:match("^([^,]+),?(%d*)$")
    if not host then return end
    if host == "." or host == "(local)" then host = "localhost" end
  end
  local login = user and encode(user) .. (password and ":" .. encode(password) or "") .. "@" or ""
  local url = ("%s://%s%s%s/%s"):format(kind, login, host, port and port ~= "" and ":" .. port or "", database or "")
  if kind == "sqlserver" and (value.trustservercertificate or ""):lower() == "true" then
    url = url .. "?trustServerCertificate=true"
  end
  return url
end

function M.find(root)
  local found = {}
  local base = vim.fs.basename(root)
  local function strings(path, dir)
    for name, connection in pairs(project.json(path).ConnectionStrings or {}) do
      local url = type(connection) == "string" and M.url(connection, dir)
      if url then found[base .. " " .. name] = url end
    end
  end
  for _, csproj in ipairs(project.files(root, { "*.csproj" })) do
    local dir = vim.fs.dirname(csproj)
    strings(dir .. "/appsettings.json", dir)
    strings(dir .. "/appsettings.Development.json", dir)
    local secrets = project.read(csproj):match("<UserSecretsId>%s*([%w%-%._]+)%s*<")
    if secrets then strings(vim.env.HOME .. "/.microsoft/usersecrets/" .. secrets .. "/secrets.json", dir) end
  end
  for _, dir in ipairs({ root, vim.fn.getcwd() }) do
    local url = ("\n" .. project.read(dir .. "/.env")):match("\n%s*DATABASE_URL%s*=%s*[\"']?([^%s\"']+)")
    if url and url:match("^%a[%w+]*:") then found[base .. " .env"] = url:gsub("^postgres:", "postgresql:") end
  end
  return found
end

function M.connect(buf)
  local root = project.current()
  if not root then return end
  local found = M.find(root)
  if next(found) then vim.g.dbs = vim.tbl_extend("keep", vim.g.dbs or {}, found) end
  for _, url in pairs(found) do
    local kind = url:match("^%a+")
    if clients[kind] and vim.fn.executable(clients[kind]) ~= 1 then
      vim.notify_once(("Install %s to query this project's database from Neovim."):format(clients[kind]), vim.log.levels.WARN, { title = "Database" })
    end
  end
  if buf and not vim.b[buf].db and not vim.b[buf].dbui_db_key_name then
    local urls = vim.tbl_values(found)
    if #urls == 1 then vim.b[buf].db = urls[1] end
  end
end

local function run_mapping(mapping)
  local command = mapping.rhs:gsub("^:<C%-[uU]>", ""):gsub("^:", ""):gsub("<CR>$", "")
  command = command:gsub("<[sS][iI][dD]>", "<SNR>" .. mapping.sid .. "_")
  vim.cmd(command)
end

-- Executes the active visual selection, an explicit range, or the whole query buffer.
function M.execute(range)
  if vim.bo.buftype ~= "" or not (sql[vim.bo.filetype] or vim.b.dbui_db_key_name) then
    return vim.notify("Not a query buffer - open one from the database UI (Space D u)", vim.log.levels.WARN)
  end
  require("lazy").load({ plugins = { "vim-dadbod-ui" } })
  if vim.fn.empty(vim.b.db or "") == 1 and vim.fn.empty(vim.g.db or "") == 1
    and vim.fn.empty(vim.w.db or "") == 1 and vim.fn.empty(vim.t.db or "") == 1
    and vim.fn.empty(vim.env.DATABASE_URL or "") == 1 then
    return vim.notify("No database for this buffer - open a query from the database UI (Space D u)", vim.log.levels.WARN)
  end
  local in_visual = vim.fn.mode():match("^[vV\22]") ~= nil
  if in_visual then
    vim.cmd("normal! \27")
    range = "'<,'>"
  else
    range = range or "%"
  end
  local mode = range == "%" and "n" or "x"
  local mapping = vim.fn.maparg("<Plug>(DBUI_ExecuteQuery)", mode, false, true)
  if vim.b.dbui_db_key_name and mapping.rhs then
    run_mapping(mapping)
  else
    vim.cmd(range .. "DB")
  end
end

return M
