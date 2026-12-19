-- Picks the language server by the project's own TypeScript: version 7 is a native compiler with its own
-- server (tsc --lsp), older versions and plain JavaScript use vtsls.
local M = {}

function M.is_native(path)
  local dir = vim.fs.root(path, "node_modules/typescript/package.json")
  local version = dir and require("util.project").json(dir .. "/package.json").version
  return version ~= nil and tonumber(version:match("^%d+")) >= 7
end

-- A root_dir for one of the two servers that keeps lspconfig's own rules.
function M.root_dir(server, native)
  return function(buf, on_dir)
    if M.is_native(vim.api.nvim_buf_get_name(buf)) ~= native then return end
    local path = vim.api.nvim_get_runtime_file("lsp/" .. server .. ".lua", false)[1]
    local upstream = path and dofile(path).root_dir
    if upstream then return upstream(buf, on_dir) end
    on_dir(vim.fs.root(buf, { "tsconfig.json", "package.json", ".git" }) or vim.fn.getcwd())
  end
end

return M
