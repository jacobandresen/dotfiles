-- One left sidebar per tab: opening the explorer, Dadbod UI or test summary closes the other two.
local kinds = { snacks_picker_list = "files", dbui = "database", ["neotest-summary"] = "tests" }

local function explorers() return package.loaded.snacks and Snacks.picker.get({ source = "explorer" }) or {} end

local function sidebar_kind(buf)
  local kind = kinds[vim.bo[buf].filetype]
  if kind ~= "files" then return kind end
  -- Every Snacks picker has this list filetype; only the explorer is a sidebar.
  return vim.iter(explorers()):any(function(picker) return picker.list.win.buf == buf end) and kind or nil
end

-- When buf is a sidebar, closes the current tab's other ones and returns true.
local function keep_sidebar(buf)
  local kind = sidebar_kind(buf)
  if not kind then return false end
  if kind ~= "files" then
    for _, picker in ipairs(explorers()) do picker:close() end
  end
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local other = vim.api.nvim_win_is_valid(win) and sidebar_kind(vim.api.nvim_win_get_buf(win))
    if other and other ~= kind then vim.api.nvim_win_close(win, false) end
  end
  return true
end

local pending = {}
vim.api.nvim_create_autocmd({ "FileType", "BufWinEnter" }, {
  group = vim.api.nvim_create_augroup("one_sidebar", { clear = true }),
  callback = function(ev)
    if not kinds[vim.bo[ev.buf].filetype] then return end
    local tab = vim.api.nvim_get_current_tabpage()
    if pending[tab] then
      table.insert(pending[tab], 1, ev.buf) -- the newest sidebar wins
      return
    end
    pending[tab] = { ev.buf }
    vim.schedule(function()
      local buffers = pending[tab]
      pending[tab] = nil
      if not vim.api.nvim_tabpage_is_valid(tab) then return end
      for _, buf in ipairs(buffers) do
        for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
          if vim.api.nvim_win_get_buf(win) == buf
            and vim.api.nvim_win_call(win, function() return keep_sidebar(buf) end) then
            return
          end
        end
      end
    end)
  end,
})

-- Replace LazyVim's checktime augroup so BufEnter is included without firing twice.
vim.api.nvim_create_autocmd({ "FocusGained", "TermClose", "TermLeave", "BufEnter" }, {
  group = vim.api.nvim_create_augroup("lazyvim_checktime", { clear = true }),
  callback = function()
    vim.schedule(function()
      if vim.fn.mode() ~= "c" and vim.bo.buftype == "" then vim.cmd("checktime") end
    end)
  end,
})
