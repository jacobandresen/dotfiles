-- Copilot is used when signed in, Ollama otherwise; its ghost text is cut to fit the cursor.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
vim.opt.rtp:prepend(root .. "/nvim")
local copilot = require("util.copilot")
local function eq(want, got, what)
	assert(vim.deep_equal(want, got), what .. ": wanted " .. vim.inspect(want) .. ", got " .. vim.inspect(got))
end

local dir = vim.fn.tempname()
vim.fn.mkdir(dir, "p")

-- Ghost text: the provider follows the server's status.
package.loaded["minuet"] = { config = {} }
local function provider_after(kind)
	copilot.server.handlers.didChangeStatus(nil, { kind = kind })
	return require("minuet").config.provider
end
eq("openai_fim_compatible", copilot.provider(), "Before the check")
eq("copilot", provider_after("Normal"), "Signed in")
eq("copilot", provider_after("Warning"), "A warning")
eq("openai_fim_compatible", provider_after("Error"), "Signed out")

-- Ghost text: an in-process server answers with a range around the cursor.
local items
local id = assert(vim.lsp.start({
	name = "copilot",
	cmd = function()
		return {
			request = function(method, _, done)
				done(nil, method == "initialize" and { capabilities = {} } or { items = items })
				return true, 1
			end,
			notify = function() return true end,
			is_closing = function() return false end,
			terminate = function() end,
		}
	end,
}))
vim.wait(1000, function() return vim.lsp.get_client_by_id(id).initialized end, 10)
local function complete(line, col, text, from, to)
	vim.api.nvim_buf_set_lines(0, 0, -1, false, { line })
	vim.wo.virtualedit = "all"
	vim.api.nvim_win_set_cursor(0, { 1, col })
	items = { { insertText = text, range = { start = { line = 0, character = from }, ["end"] = { line = 0, character = to } } } }
	local got
	require("minuet.backends.copilot").complete({}, function(data) got = data end)
	vim.wait(1000, function() return got ~= nil end, 10)
	return got
end
eq({ "bar()\nbaz" }, complete("  foo", 5, "  foobar()\r\nbaz", 0, 5), "Typed text is not repeated")
eq({ "x" }, complete("f()", 2, "f(x)", 0, 3), "Text after the cursor is not repeated")
eq({ "é" }, complete("æø = ", 7, "æø = é", 0, 5), "UTF-16 ranges")
eq({}, complete("f(a)", 2, "f(x, y)", 0, 4), "Text that would be replaced")

-- Which files Copilot reads.
local function attaches(name)
	local buf = vim.api.nvim_create_buf(true, false)
	vim.api.nvim_buf_set_name(buf, name ~= "" and dir .. "/" .. name or "")
	local found = false
	copilot.server.root_dir(buf, function() found = true end)
	return found
end
eq(false, attaches("outside.lua"), "A file outside a repository")
vim.fn.mkdir(dir .. "/.git")
eq(true, attaches("a.lua"), "A project file")
for _, name in ipairs({ "", ".env", ".env.local", "appsettings.Development.json", "secrets.json", "result.dbout", "server.pem", "auth.json" }) do
	eq(false, attaches(name), "A private file: " .. name)
end
do -- typing on while the answer is on its way
	local remaining = require("minuet.backends.copilot").remaining
	assert(remaining("if n < 2:", "    ", 4, "    if n", 8) == " < 2:")
	assert(remaining("if n < 2:", "    ", 4, "    ", 4) == "if n < 2:")
	assert(remaining("if n < 2:", "    ", 4, "    while", 9) == nil, "Typed something else")
	assert(remaining("if n", "    ", 4, "    if n", 8) == nil, "Nothing left")
	assert(remaining("x)", "f()", 2, "f(x)", 3) == ")")
end
print("copilot: sign-in checks, fallback and ghost text passed")
vim.cmd("qa!")
