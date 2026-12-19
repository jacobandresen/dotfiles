-- Execute SQL through Dadbod UI when possible to retain bind parameters and history.
local M = {}

local sql = { sql = true, mysql = true, plsql = true }

-- query commands only make sense in a query buffer; say so instead of
-- letting dadbod-ui guess a connection
local function query_buffer()
  if vim.bo.buftype == "" and (sql[vim.bo.filetype] or vim.b.dbui_db_key_name) then
    return true
  end
  vim.notify("Not a query buffer - open one from the database UI (Space D u)", vim.log.levels.WARN)
end

-- DBUI exposes buffer-local Ex actions through its public <Plug> mappings.
local function run_mapping(mapping)
  local command = mapping.rhs:gsub("^:<C%-[uU]>", ""):gsub("^:", ""):gsub("<CR>$", "")
  command = command:gsub("<[sS][iI][dD]>", "<SNR>" .. mapping.sid .. "_")
  vim.cmd(command)
end

-- Runs the selection or whole buffer, including DBUI parameters and history.
function M.execute(range)
  if not query_buffer() then return end
  require("lazy").load({ plugins = { "vim-dadbod-ui" } })
  if vim.fn.empty(vim.b.db or "") == 1 and vim.fn.empty(vim.g.db or "") == 1
    and vim.fn.empty(vim.w.db or "") == 1 and vim.fn.empty(vim.t.db or "") == 1
    and vim.fn.empty(vim.env.DATABASE_URL or "") == 1 then
    return vim.notify("No database for this buffer - open a query from the database UI (Space D u)", vim.log.levels.WARN)
  end
  if range ~= "%" and vim.fn.mode():match("^[vV\22]") then
    -- leave Visual mode first so '< and '> hold this selection
    vim.cmd("normal! \27")
  end
  -- Use DBUI's public mapping so bind parameters and last-query info work.
  -- Execute its Ex action directly: queued keys can run in the result window.
  local mode = range == "%" and "n" or "x"
  local mapping = vim.fn.maparg("<Plug>(DBUI_ExecuteQuery)", mode, false, true)
  if vim.b.dbui_db_key_name and mapping.rhs then
    run_mapping(mapping)
  else
    vim.cmd(range .. "DB")
  end
end

-- First and last line of the statement at a line: from after the previous ";" to the next one. Semicolons
-- count at the end of a line, outside strings, comments and dollar-quoted bodies.
function M.statement_range(lines, at)
  local first, quote
  for number, line in ipairs(lines) do
    local text, ended = line, false
    if not first and not quote and text:match("%S") and not text:match("^%s*%-%-") then first = number end
    while text ~= "" do
      if quote then
        local _, stop = text:find(quote, 1, true)
        if not stop then break end
        text, quote = text:sub(stop + 1), nil
      else
        local start, stop, token = text:find("([%-'\"/$;])")
        if not start then
          if text:match("%S") then ended = false end
          break
        end
        if text:sub(1, start - 1):match("%S") then ended = false end
        local rest = text:sub(start)
        if token == ";" then
          ended = true
        elseif rest:match("^%-%-") then
          break
        elseif rest:match("^/%*") then
          quote, stop = "*/", start + 1
        elseif token == "'" or token == '"' then
          quote = token
        elseif rest:match("^%$[%w_]*%$") then
          quote = rest:match("^%$[%w_]*%$")
          stop = start + #quote - 1
        end
        if token ~= ";" and not rest:match("^/%*") then ended = false end
        text = text:sub(stop + 1)
      end
    end
    if ended and not quote then
      if first and at <= number then return first, number end
      first = nil
    end
  end
  if first then
    local last = #lines
    while last > first and not lines[last]:match("%S") do last = last - 1 end
    return first, last
  end
end

-- Runs only the statement at the cursor.
function M.execute_statement()
  if not query_buffer() then return end
  local first, last = M.statement_range(vim.api.nvim_buf_get_lines(0, 0, -1, false), vim.fn.line("."))
  if not first then return vim.notify("No SQL statement here", vim.log.levels.WARN) end
  vim.fn.setpos("'<", { 0, first, 1, 0 })
  vim.fn.setpos("'>", { 0, last, math.max(1, #vim.fn.getline(last)), 0 })
  M.execute("'<,'>")
end

return M
