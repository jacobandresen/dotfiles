-- Only deviations from LazyVim defaults (<C-arrows>, <A-j>/<A-k>, <leader><tab>, <leader>e, etc.).
local map = vim.keymap.set

map("n", "x", '"_x') -- delete char without yanking
map("x", "p", "P") -- paste over selection without clobbering register
map("n", "Y", "^y$") -- yank from first non-blank to end of line

-- center screen on jumps/searches (zv opens folds)
map("n", "n", "'Nn'[v:searchforward].'zzzv'", { expr = true, desc = "Next Search Result" })
map("n", "N", "'nN'[v:searchforward].'zzzv'", { expr = true, desc = "Prev Search Result" })
map("n", "<C-o>", "<C-o>zzzv")
map("n", "<C-d>", "<C-d>zzzv")
map("n", "<C-u>", "<C-u>zzzv")

-- lazydocker, next to LazyVim's <leader>gg (Lazygit)
map("n", "<leader>gd", function() Snacks.lazydocker() end, { desc = "Lazydocker" })
