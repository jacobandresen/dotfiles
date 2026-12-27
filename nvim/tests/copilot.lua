-- Native Neovim 0.12 inline completion (Copilot LSP): privacy filtering, full/line/word accept, and dismiss.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
vim.opt.rtp:prepend(root .. "/nvim")
vim.g.mapleader = " "
local specs = dofile("nvim/lua/plugins/ai.lua")
local lsp_spec = assert(specs[1] and specs[1][1] == "neovim/nvim-lspconfig" and specs[1])
local copilot_server = assert(lsp_spec.opts.servers.copilot)
assert(copilot_server.mason == false, "Copilot LSP must not auto-download via Mason on local-only hosts")
lsp_spec.init()

local function eq(want, got, what)
  assert(vim.deep_equal(want, got), what .. ": wanted " .. vim.inspect(want) .. ", got " .. vim.inspect(got))
end

local dir = vim.fn.tempname()
vim.fn.mkdir(dir, "p")

-- Privacy guard: which files Copilot attaches to.
local function attaches(name)
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(buf, name ~= "" and dir .. "/" .. name or "")
  local found = false
  copilot_server.root_dir(buf, function() found = true end)
  vim.api.nvim_buf_delete(buf, { force = true })
  return found
end
eq(false, attaches("outside.lua"), "A file outside a repository")
vim.fn.mkdir(dir .. "/.git")
eq(true, attaches("a.lua"), "A project file")
for _, name in ipairs({ "", ".env", ".env.local", "appsettings.Development.json", "secrets.json", "result.dbout", "server.pem", "auth.json" }) do
  eq(false, attaches(name), "A private file: " .. name)
end

-- End-to-end native vim.lsp.inline_completion with an in-process mock Copilot server.
local items = {}
local requests = 0
local id = assert(vim.lsp.start({
  name = "copilot",
  cmd = function()
    return {
      request = function(method, _, done)
        if method == "initialize" then
          done(nil, { capabilities = { inlineCompletionProvider = true } })
        elseif method == "textDocument/inlineCompletion" then
          requests = requests + 1
          vim.schedule(function() done(nil, { items = items }) end)
        else
          done(nil, {})
        end
        return true, requests + 1
      end,
      notify = function() return true end,
      is_closing = function() return false end,
      terminate = function() end,
    }
  end,
}))
assert(vim.wait(1000, function() return vim.lsp.get_client_by_id(id).initialized end, 10))
vim.wait(20, function() return false end) -- let Client:on_attach's vim.schedule initialize Completor
assert(vim.lsp.inline_completion.is_enabled({ bufnr = 0 }), "Buffer must enable native inline_completion")

-- Headless `-l` stays in normal mode during vim.wait; report insert mode while exercising Completor.
local get_mode = vim.api.nvim_get_mode
local in_insert = false
vim.api.nvim_get_mode = function()
  if in_insert then return { mode = "i", blocking = false } end
  return get_mode()
end

local ns = vim.api.nvim_create_namespace("nvim.lsp.inline_completion")
local function exercise(line, col, insert_text, from, to, key)
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { line })
  vim.wo.virtualedit = "all"
  vim.api.nvim_win_set_cursor(0, { 1, col })
  items = {
    {
      insertText = insert_text,
      range = { start = { line = 0, character = from }, ["end"] = { line = 0, character = to } },
    },
  }
  local before = requests
  in_insert = true
  vim.api.nvim_exec_autocmds("InsertEnter", { buffer = 0 })
  assert(vim.wait(1000, function()
    return requests > before and #vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, {}) > 0
  end, 10), "Inline completion ghost extmark did not appear")
  local map = vim.fn.maparg(key, "i", false, true)
  assert(type(map.callback) == "function", "Missing insert mapping for " .. key)
  map.callback()
  vim.wait(50, function() return false end)
  in_insert = false
  vim.api.nvim_exec_autocmds("InsertLeave", { buffer = 0 })
  return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

eq({ "  foobar(x, y)", "  return 1" }, exercise("  foo", 5, "  foobar(x, y)\n  return 1", 0, 5, "<A-a>"), "Accept all")
eq({ "  foobar(x, y)" }, exercise("  foo", 5, "  foobar(x, y)\n  return 1", 0, 5, "<A-l>"), "Accept line")
eq({ "  foobar(x," }, exercise("  foo", 5, "  foobar(x, y)\n  return 1", 0, 5, "<A-w>"), "Accept word")
eq({ "f(a,)" }, exercise("f()", 2, "f(a, b)", 0, 3, "<A-w>"), "Accept word preserves text after cursor")
eq({ "  foo" }, exercise("  foo", 5, "  foobar()", 0, 5, "<A-e>"), "Dismiss leaves buffer unchanged")
vim.api.nvim_get_mode = get_mode

-- Toggle shortcut <leader>ug
vim.notify = function() end
vim.api.nvim_feedkeys(vim.keycode("<Space>ug"), "xt", false)
eq(false, vim.lsp.inline_completion.is_enabled(), "Toggle off")
vim.api.nvim_feedkeys(vim.keycode("<Space>ug"), "xt", false)
eq(true, vim.lsp.inline_completion.is_enabled(), "Toggle on")

vim.fn.delete(dir, "rf")
print("copilot: privacy checks and native 0.12 inline completion (accept all/line/word/dismiss/toggle) passed")
vim.cmd("qa!")
