local M = {}

function M.ignore(buf)
  if not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_buf_is_loaded(buf) then return true end
  local buftype = vim.bo[buf].buftype
  if buftype ~= "" and buftype ~= "nofile" then return true end

  -- The plugin's file-size check misses unsaved and scratch buffers.
  local lines = vim.api.nvim_buf_line_count(buf)
  if lines > 10000 or vim.api.nvim_buf_get_offset(buf, lines) > M.opts.max_file_size * 1024 * 1024 then return true end

  for _, language in ipairs({ "markdown", "markdown_inline" }) do
    local ok, loaded = pcall(vim.treesitter.language.add, language)
    if not ok or not loaded then
      vim.notify_once(
        "Markdown rendering unavailable: "
          .. language
          .. " parser could not load ("
          .. tostring(loaded)
          .. "). Run :TSInstall markdown markdown_inline, then reopen the buffer.",
        vim.log.levels.WARN
      )
      return true
    end
  end
  return false
end

M.opts = {
  enabled = true,
  max_file_size = 1,
  debounce = 150,
  ignore = M.ignore,
  anti_conceal = { enabled = false },
  sign = { enabled = false },
  latex = { enabled = false },
}

return M
