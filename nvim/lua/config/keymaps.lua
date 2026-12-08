-- Only additions/deviations; LazyVim already provides window resize
-- (<C-arrows>), line moving (<A-j>/<A-k>), tabs (<leader><tab>...), and
-- Snacks explorer toggling (<leader>e via the snacks_explorer extra).
local map = vim.keymap.set

-- delete single character without copying into register
map("n", "x", '"_x')

-- paste over a selection without losing the register, so it can be repeated
map("x", "p", "P")

-- yank to end of line, starting at the first non-blank
map("n", "Y", "^y$")

-- center screen on jumps/searches (zv opens folds). n/N keep LazyVim's
-- "n always searches forward" behaviour.
map("n", "n", "'Nn'[v:searchforward].'zzzv'", { expr = true, desc = "Next Search Result" })
map("n", "N", "'nN'[v:searchforward].'zzzv'", { expr = true, desc = "Prev Search Result" })
map("n", "<C-o>", "<C-o>zzzv")
map("n", "<C-d>", "<C-d>zzzv")
map("n", "<C-u>", "<C-u>zzzv")

-- Snacks picker (LazyVim default): only deviations from LazyVim's own <leader>f/s defaults
map("n", "<leader>fI", function() Snacks.picker.files({ hidden = true, ignored = true }) end, { desc = "Find Files (incl. ignored)" })
map("n", "<leader>sB", function() Snacks.picker.lines({ matcher = { fuzzy = false } }) end, { desc = "Buffer Lines (exact)" })

-- lazydocker, next to LazyVim's <leader>gg (Lazygit)
map("n", "<leader>gd", function() Snacks.lazydocker() end, { desc = "Lazydocker" })
map("n", "<leader>gD", function() require("taskbay").review() end, { desc = "Changed Files (Diff)" })

-- LSP restart next to LazyVim's <leader>cl (Lsp Info)
map("n", "<leader>cL", "<cmd>lsp restart<cr>", { desc = "Restart LSP" })
map("n", "<leader>cF", function()
  vim.lsp.buf.code_action({ context = { only = { "source.fixAll" } }, apply = true })
end, { desc = "Fix All Diagnostics" })

-- text transforms (JSON/URL/HTML/Base64) on the selection or whole buffer
map({ "n", "x" }, "<leader>ct", function() require("util.transform").pick() end, { desc = "Transform Text" })
