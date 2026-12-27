-- Mutual exclusion for left sidebars: Snacks explorer, Dadbod UI, and Neotest summary.
local kinds = { snacks_picker_list = "files", dbui = "database", ["neotest-summary"] = "tests" }

local function keep_sidebar(kind)
  local current = vim.api.nvim_get_current_win()
  local closing = {}
  if kind ~= "files" and package.loaded.snacks then
    for _, picker in ipairs(Snacks.picker.get({ source = "explorer" })) do
      for _, part in ipairs({ picker.list, picker.input, picker.preview }) do
        if part and part.win and part.win.win then closing[part.win.win] = true end
      end
      picker:close()
    end
  end
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_is_valid(win) then
      local ft = vim.bo[vim.api.nvim_win_get_buf(win)].filetype
      if (ft == "dbui" or ft == "neotest-summary") and kinds[ft] ~= kind then
        vim.api.nvim_win_close(win, false)
      end
    end
  end
  if closing[current] then
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if not closing[win] and vim.api.nvim_win_get_config(win).relative == ""
        and vim.bo[vim.api.nvim_win_get_buf(win)].buftype ~= "nofile" then
        vim.api.nvim_set_current_win(win)
        break
      end
    end
  elseif vim.api.nvim_win_is_valid(current) then
    vim.api.nvim_set_current_win(current)
  end
end

local pending = {}
vim.api.nvim_create_autocmd({ "FileType", "BufWinEnter" }, {
  group = vim.api.nvim_create_augroup("one_sidebar", { clear = true }),
  callback = function(ev)
    if not kinds[vim.bo[ev.buf].filetype] then return end
    local tab = vim.api.nvim_get_current_tabpage()
    if pending[tab] then
      pending[tab][#pending[tab] + 1] = ev.buf
      return
    end
    local buffers = { ev.buf }
    pending[tab] = buffers
    vim.schedule(function()
      pending[tab] = nil
      if not vim.api.nvim_tabpage_is_valid(tab) then return end
      for i = #buffers, 1, -1 do
        local buf = buffers[i]
        if vim.api.nvim_buf_is_valid(buf) then
          for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
            if vim.api.nvim_win_get_buf(win) == buf then
              local claimed = false
              vim.api.nvim_win_call(win, function()
                local kind = kinds[vim.bo[buf].filetype]
                if kind == "files" then
                  local is_explorer = false
                  if package.loaded.snacks then
                    for _, picker in ipairs(Snacks.picker.get({ source = "explorer" })) do
                      if picker.list.win.buf == buf then is_explorer = true end
                    end
                  end
                  if not is_explorer then return end
                end
                if kind then
                  keep_sidebar(kind)
                  claimed = true
                end
              end)
              if claimed then return end
            end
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
