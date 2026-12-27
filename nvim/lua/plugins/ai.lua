-- Native Neovim 0.12 inline ghost text (GitHub Copilot LSP) and taskbay.nvim (pi on local Ollama).
-- Separating Copilot ghost text from Ollama leaves Ollama's single slot dedicated 100% to pi's KV cache.
local config = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h:h:h")
local ram_gib = math.floor((vim.uv.get_total_memory() or 0) / 1024 ^ 3)
local max_agents = ram_gib >= 24 and 3 or ram_gib >= 12 and 2 or 1

local function copilot_installed()
  local mason_bin = vim.fn.stdpath("data") .. "/mason/bin/copilot-language-server"
  return vim.fn.executable("copilot-language-server") == 1 or vim.fn.executable(mason_bin) == 1
end

local function is_secret(name)
  return name:match("^%.env") or name:match("^appsettings.*%.json$") or name:match("secrets?%.")
    or name:match("%.pem$") or name:match("%.key$") or name:match("%.pfx$") or name:match("^id_%w+$")
    or name == "auth.json" or name == "credentials.json" or name == ".npmrc" or name == ".netrc" or name == ".pgpass"
end

-- Trims a multi-word or multi-line inline completion item to the next word or current line.
local function partial_accept(unit)
  return function(item)
    if type(item.insert_text) ~= "string" then return item end
    local row_1, cursor_col = unpack(vim.api.nvim_win_get_cursor(0))
    local cursor_row = row_1 - 1
    local start_row, start_col = cursor_row, cursor_col
    if item.range then start_row, start_col = item.range:to_extmark() end
    if start_row ~= cursor_row or cursor_col < start_col then return item end
    local prefix_len = cursor_col - start_col
    local rest = item.insert_text:sub(prefix_len + 1):gsub("\r\n", "\n")
    if rest == "" then return nil end
    local chunk
    if unit == "word" then
      chunk = rest:match("^\n%s*%S+") or rest:match("^%s*%S+") or rest
    elseif rest:find("\n", 1, true) then
      chunk = rest:match("^[^\n]+") or rest:match("^\n[^\n]*") or rest
    else
      return item
    end
    item.insert_text = item.insert_text:sub(1, prefix_len) .. chunk
    if item.range then
      item.range = vim.range.extmark(0, start_row, start_col, cursor_row, cursor_col)
    end
    return item
  end
end

local copilot_server = {
  mason = false, -- opt-in (~730 MB): install once with :MasonInstall copilot-language-server
  enabled = copilot_installed(),
  root_dir = function(buf, on_dir)
    local name = vim.fs.basename(vim.api.nvim_buf_get_name(buf)):lower()
    local root = vim.bo[buf].buftype == "" and name ~= "" and vim.fs.root(buf, ".git")
    if root and vim.bo[buf].filetype ~= "dbout" and not name:match("%.dbout$") and not is_secret(name) then
      on_dir(root)
    end
  end,
}

local function setup_inline_completion()
  local ic = vim.lsp.inline_completion
  ic.enable(true)
  local map = vim.keymap.set
  map("i", "<A-a>", function() ic.get() end, { desc = "Accept Ghost Text" })
  map("i", "<A-l>", function() ic.get({ on_accept = partial_accept("line") }) end, { desc = "Accept Ghost Line" })
  map("i", "<A-w>", function() ic.get({ on_accept = partial_accept("word") }) end, { desc = "Accept Ghost Word" })
  map("i", "<A-]>", function() ic.select({ count = 1 }) end, { desc = "Next Ghost Text" })
  map("i", "<A-[>", function() ic.select({ count = -1 }) end, { desc = "Prev Ghost Text" })
  map("i", "<A-e>", function() ic.get({ on_accept = function() return nil end }) end, { desc = "Dismiss Ghost Text" })
  map("n", "<leader>ug", function()
    local next_state = not ic.is_enabled()
    ic.enable(next_state)
    vim.notify("Inline ghost text " .. (next_state and "enabled" or "disabled"))
  end, { desc = "Toggle Ghost Text" })
end

return {
  {
    "neovim/nvim-lspconfig",
    init = setup_inline_completion,
    opts = { servers = { copilot = copilot_server } },
  },

  {
    "jacobandresen/taskbay.nvim",
    lazy = false,
    dependencies = { "folke/snacks.nvim" },
    keys = {
      { "<leader>gD", function() require("taskbay").review() end, desc = "Task Changed Files" },
    },
    init = function() vim.env.PI_SKIP_VERSION_CHECK = "1" end,
    opts = {
      max_agents = max_agents,
      startup_agent = false,
      state_dir = vim.fn.stdpath("state") .. "/pi-issues",
      pi = {
        args = {
          "--no-mcp",
          "--theme", config .. "/themes/pi-tokyo-night-storm.json",
          "--use-theme", "tokyo-night-storm",
        },
      },
    },
  },
}
