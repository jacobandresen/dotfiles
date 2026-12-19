-- Finds the parts of a project: .NET projects, front ends, compose files and settings.
local M = {}

function M.root(path)
  return vim.fs.root(path, ".git")
    or vim.fs.root(path, function(name) return name:match("%.slnx?$") ~= nil or name == "global.json" end)
    or vim.fs.root(path, function(name) return name:match("%.csproj$") ~= nil end)
end

-- The project of the current buffer, or else of the working directory.
function M.current()
  local name = vim.bo.buftype == "" and vim.api.nvim_buf_get_name(0) or ""
  return name ~= "" and M.root(name) or M.root(vim.fn.getcwd())
end

function M.read(path)
  local file = io.open(path, "r")
  if not file then return "" end
  local text = file:read("*a")
  file:close()
  return (text:gsub("^\239\187\191", "")) -- Visual Studio writes a byte order mark
end

function M.json(path)
  local ok, value = pcall(vim.json.decode, M.read(path), { luanil = { object = true }, skip_comments = true })
  return ok and type(value) == "table" and value or {}
end

-- Files Git knows about or would add, so never node_modules or build output; by Git patterns such as "*.csproj".
function M.files(root, patterns)
  local command = vim.list_extend({ "git", "ls-files", "-co", "--exclude-standard", "--" }, patterns)
  local ok, process = pcall(vim.system, command, { cwd = root, text = true })
  local result = ok and process:wait(5000) or { code = 1 }
  if result.code ~= 0 then return vim.fn.globpath(root, (patterns[1]:gsub("^%*", "*")), false, true) end
  local files = {}
  for name in result.stdout:gmatch("[^\n]+") do
    local path = vim.fs.joinpath(root, name)
    if vim.uv.fs_stat(path) then files[#files + 1] = path end
  end
  table.sort(files)
  return files
end

return M
