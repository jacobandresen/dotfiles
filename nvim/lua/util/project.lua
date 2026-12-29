-- Shared project root, file reading, JSON decoding, tool lookup, and MSBuild quickfix error parsing.
local M = {}

function M.root(path)
  return vim.fs.root(path, ".git")
    or vim.fs.root(path, function(name) return name:match("%.slnx?$") ~= nil or name == "global.json" end)
    or vim.fs.root(path, function(name) return name:match("%.csproj$") ~= nil end)
end

function M.current()
  local name = vim.bo.buftype == "" and vim.api.nvim_buf_get_name(0) or ""
  return name ~= "" and M.root(name) or M.root(vim.fn.getcwd())
end

function M.read(path)
  local file = io.open(path, "r")
  if not file then return "" end
  local text = file:read("*a")
  file:close()
  return (text:gsub("^\239\187\191", "")) -- strip UTF-8 BOM
end

function M.json(path)
  local ok, value = pcall(vim.json.decode, M.read(path), { luanil = { object = true }, skip_comments = true })
  return ok and type(value) == "table" and value or {}
end

-- Whether a program is on $PATH or in Mason's bin, which joins $PATH only once Mason loads.
function M.installed(name)
  return vim.fn.executable(name) == 1 or vim.fn.executable(vim.fn.stdpath("data") .. "/mason/bin/" .. name) == 1
end

function M.files(root, pattern)
  local command = { "git", "ls-files", "-co", "--exclude-standard", "--", pattern }
  local ok, process = pcall(vim.system, command, { cwd = root, text = true })
  local result = ok and process:wait(5000) or { code = 1 }
  if result.code ~= 0 then return vim.fn.globpath(root, pattern, false, true) end
  local files = {}
  for name in result.stdout:gmatch("[^\n]+") do
    local path = vim.fs.joinpath(root, name)
    if vim.uv.fs_stat(path) then files[#files + 1] = path end
  end
  table.sort(files)
  return files
end

function M.dotnet_errors(output)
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

return M
