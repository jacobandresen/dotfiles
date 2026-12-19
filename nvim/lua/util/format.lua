-- Prettier and CSharpier start a whole runtime per run, so a save would wait for them. They format
-- after the write instead and the result is written again; conform drops it when the buffer changed
-- meanwhile and waits for it on exit. Every other formatter keeps LazyVim's format-before-write.
local M = {}
local slow = { prettier = true, csharpier = true }
local conform

local function is_slow(buf)
  local formatters = conform.formatters_by_ft[vim.bo[buf].filetype]
  return type(formatters) == "table" and slow[formatters[1]] == true
end

function M.setup()
  -- LazyVim calls this before each write; <leader>cf and :LazyFormat pass force and still format at once.
  local format = LazyVim.format.format
  LazyVim.format.format = function(opts)
    opts = opts or {}
    if not conform then -- loaded by the first save
      conform = require("conform")
      conform.setup({
        format_after_save = function(buf)
          if is_slow(buf) and LazyVim.format.enabled(buf) then return { timeout_ms = 3000 } end
        end,
      })
    end
    if opts.force or not is_slow(opts.buf or vim.api.nvim_get_current_buf()) then return format(opts) end
  end
end

return M
