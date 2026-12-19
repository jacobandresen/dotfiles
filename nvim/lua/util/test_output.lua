local M = {}
local client
local active, panels = {}, {}

local function panel(tab)
  tab = tab or vim.api.nvim_get_current_tabpage()
  if not panels[tab] then panels[tab] = { tab = tab } end
  return panels[tab]
end

local function visible(state)
  return state.win
    and vim.api.nvim_win_is_valid(state.win)
    and vim.api.nvim_win_get_tabpage(state.win) == state.tab
    and vim.api.nvim_win_get_buf(state.win) == state.buf
end

local function request_refresh(state)
  if state.pending then return end
  state.pending = true
  vim.defer_fn(function()
    state.pending = false
    if panels[state.tab] == state and vim.api.nvim_tabpage_is_valid(state.tab) then M.refresh(state.tab) end
  end, 100)
end

vim.api.nvim_create_autocmd("TabClosed", {
  group = vim.api.nvim_create_augroup("test_output_tabs", { clear = true }),
  callback = function()
    for tab, state in pairs(panels) do
      if not vim.api.nvim_tabpage_is_valid(tab) then
        panels[tab] = nil
        if state.buf and vim.api.nvim_buf_is_valid(state.buf) then
          vim.api.nvim_buf_delete(state.buf, { force = true })
        end
      end
    end
  end,
})

local function clean_text(value)
  return value
    :gsub("\27%[[0-?]*[ -/]*[@-~]", "")
    :gsub("\27%][^\7\27]*[\7]", "")
    :gsub("\27%][^\27]*\27\\", "")
    :gsub("\r\n?", "\n")
    :gsub("[%z\1-\8\11\12\14-\31\127]", "")
end

local function read_tail(path)
  local file, err = io.open(path, "rb")
  if not file then return nil, err end
  local offset = math.max(0, file:seek("end") - 1024 * 1024)
  file:seek("set", offset)
  local content = file:read("*a")
  file:close()
  return (offset > 0 and "Output truncated: showing the last 1 MiB.\n" or "") .. content
end

function M.refresh(tab)
  local state = panels[tab or vim.api.nvim_get_current_tabpage()]
  if not state or not visible(state) then return end
  local buf, win, selected = state.buf, state.win, state.selected
  local content = selected and selected.text or "Run a test to see its output."
  if selected and selected.file then
    local output, err = read_tail(selected.file)
    if output then
      content = (selected.text and selected.text .. "\n\n" or "") .. output
    else
      content = "Cannot read test output: " .. tostring(err)
      if not selected.read_error then
        selected.read_error = true
        vim.notify(content, vim.log.levels.ERROR, { title = "Tests" })
      end
    end
  end
  content = clean_text(content)
  if content == "" then
    content = selected and selected.running and "Test process running; waiting for output." or "No output."
  end
  if content ~= state.content then
    local lines = vim.split(content, "\n", { plain = true })
    local follow = vim.api.nvim_win_get_cursor(win)[1] >= vim.api.nvim_buf_line_count(buf)
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable = false
    state.content = content
    if follow then vim.api.nvim_win_set_cursor(win, { #lines, 0 }) end
  end
  if visible(state) then
    local name = selected and selected.source and vim.fs.basename(selected.source):gsub("%%", "%%%%") or ""
    vim.wo[win].winbar = "%#Title# Output %*%#Comment#"
      .. name
      .. "%*%=%#Comment#"
      .. (selected and selected.running and "running " or "results ")
      .. "%*"
  end
end

function M.buffer()
  local state = panel()
  if not state.buf or not vim.api.nvim_buf_is_valid(state.buf) then
    local buf = vim.api.nvim_create_buf(false, true)
    state.buf, state.content = buf, nil
    vim.bo[buf].filetype = "neotest-output"
    vim.bo[buf].bufhidden = "hide"
    vim.bo[buf].swapfile = false
    vim.bo[buf].modifiable = false
    vim.keymap.set("n", "q", M.close, { buffer = buf, desc = "Close Test Output" })
  end
  return state.buf
end

function M.open(opts)
  opts = opts or {}
  local state = panel()
  local source = vim.api.nvim_get_current_win()
  if not visible(state) then
    local anchor = source
    if vim.bo[vim.api.nvim_win_get_buf(anchor)].filetype == "neotest-summary" then
      for _, candidate in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if
          vim.api.nvim_win_get_config(candidate).relative == ""
          and vim.bo[vim.api.nvim_win_get_buf(candidate)].filetype ~= "neotest-summary"
        then
          anchor = candidate
          break
        end
      end
    end
    vim.api.nvim_win_call(anchor, function()
      vim.cmd("belowright split")
      state.win = vim.api.nvim_get_current_win()
    end)
    local win = state.win
    vim.api.nvim_win_set_buf(win, M.buffer())
    vim.api.nvim_win_set_height(win, math.max(5, math.min(12, math.floor(vim.o.lines * 0.25))))
    vim.wo[win].number = false
    vim.wo[win].relativenumber = false
    vim.wo[win].signcolumn = "no"
    vim.wo[win].wrap = false
    vim.wo[win].winhighlight = "WinBar:Normal,WinBarNC:Normal"
  end
  M.refresh()
  vim.api.nvim_set_current_win(opts.enter and state.win or source)
end

function M.close()
  local state = panel()
  if visible(state) then vim.api.nvim_win_close(state.win, false) end
  state.win = nil
end

function M.toggle()
  if visible(panel()) then
    M.close()
  else
    M.open()
  end
end

function M.show(opts)
  opts = type(opts) == "string" and { position_id = opts } or (opts or {})
  local state = panel()
  local function show(selection)
    if panels[state.tab] ~= state then return end
    state.selected = selection
    if vim.api.nvim_get_current_tabpage() == state.tab then
      M.open(opts)
    else
      request_refresh(state)
    end
  end
  local path, row = vim.api.nvim_buf_get_name(0), vim.api.nvim_win_get_cursor(0)[1] - 1
  require("nio").run(function()
    local id = opts.position_id or opts[1]
    local tree, adapter
    if id then
      tree, adapter = client:get_position(id, opts)
    else
      tree, adapter = client:get_nearest(path, row, opts)
    end
    if not tree then
      return vim.notify(
        "No test selected. Open a test file or select a test in the tree.",
        vim.log.levels.WARN,
        { title = "Tests" }
      )
    end
    for _, entry in pairs(active) do
      if entry.source == tree:data().path or vim.fs.relpath(entry.source, tree:data().path) then return show(entry) end
    end
    if client:is_running(tree:data().id, { adapter = adapter }) then
      return show({ text = "Test process starting; waiting for output.", running = true })
    end
    local result, results = nil, client:get_results(adapter)
    for _, position in tree:iter() do
      local candidate = results[position.id]
      if candidate and (candidate.output or candidate.short) then
        result = candidate
        if candidate.status == "failed" then break end
      end
    end
    if not result then return vim.notify("No output yet for this test.", vim.log.levels.INFO, { title = "Tests" }) end
    show({ file = not opts.short and result.output or nil, text = result.short, pinned = true })
  end)
end

function M.attach(opts)
  opts = type(opts) == "string" and { position_id = opts } or (opts or {})
  M.show(vim.tbl_extend("force", opts, { enter = true }))
end

-- Neotest writes each output chunk in its own task; concurrent async writes can land out of order,
-- and adapters that parse the file (Rust) then report wrong results. Synchronous writes keep order.
function M.order_writes()
  require("nio").uv.fs_write = function(...)
    local written, err = vim.uv.fs_write(...)
    return err, written
  end
end

function M.strategy(spec, context)
  local state = panel(require("nio").api.nvim_get_current_tabpage())
  spec.strategy = vim.tbl_extend("keep", spec.strategy or {}, require("neotest.config").strategies.integrated)
  local process = require("neotest.client.strategies.integrated")(spec)
  local entry = { file = process.output(), source = context.position.path, running = true }
  active[entry], state.selected = entry, entry
  local function refresh_selected()
    for _, target in pairs(panels) do
      if target.selected == entry then request_refresh(target) end
    end
  end
  refresh_selected()
  -- Stream updates directly from Neotest's output accumulator instead of polling on a timer.
  require("nio").run(function()
    local stream = process.output_stream()
    while stream() do
      refresh_selected()
    end
  end)
  local finish = process.result
  process.result = function()
    local result = finish()
    entry.running, active[entry] = false, nil
    refresh_selected()
    return result
  end
  process.attach = function() M.attach({ position_id = context.position.id }) end
  return process
end

return setmetatable(M, {
  __call = function(_, neotest_client)
    client = neotest_client
    client.listeners.run = function(adapter, id)
      local state = panel(require("nio").api.nvim_get_current_tabpage())
      state.selected = { text = "Running tests: " .. id, adapter = adapter, id = id, running = true }
      request_refresh(state)
    end
    client.listeners.results = function(adapter, results, partial)
      local targets = {}
      for _, state in pairs(panels) do
        local selected = state.selected
        if selected and selected.adapter == adapter and not (selected.source or selected.pinned) then
          targets[#targets + 1] = state
        end
      end
      if #targets == 0 then return end
      for _, state in ipairs(targets) do
        local messages, files = {}, {}
        local root = client:get_position(state.selected.id, { adapter = adapter })
        for id, result in pairs(results) do
          local position = root and root:get_key(id)
          if position and position:data().type == "test" then
            messages[#messages + 1] = result.short or (position:data().name .. ": " .. result.status)
            for _, err in ipairs(result.errors or {}) do
              messages[#messages + 1] = err.message
            end
            if result.output and not files[result.output] then
              files[result.output] = true
              local output, err = read_tail(result.output)
              messages[#messages + 1] = output or ("Cannot read test output: " .. tostring(err))
            end
          end
        end
        if #messages > 0 then
          state.selected = {
            text = table.concat(messages, "\n"),
            adapter = adapter,
            id = state.selected.id,
            running = partial,
            pinned = not partial,
          }
          request_refresh(state)
        end
      end
    end
    return M
  end,
})
