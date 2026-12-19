-- Ghost text comes from GitHub Copilot when its language server is signed in (`:LspCopilotSignIn`), else
-- from Ollama. Coding agents do not use this: pi runs them on its own default, a local Ollama model.
local M = { inline = false }

local function set_inline(signed_in)
	M.inline = signed_in
	if package.loaded["minuet"] then
		require("minuet").config.provider = M.provider()
	end
end

function M.provider() return M.inline and "copilot" or "openai_fim_compatible" end

function M.is_secret(name)
	return name:match("^%.env") or name:match("^appsettings.*%.json$") or name:match("secrets?%.")
		or name:match("%.pem$") or name:match("%.key$") or name:match("%.pfx$") or name:match("^id_%w+$")
		or name == "auth.json" or name == "credentials.json" or name == ".npmrc" or name == ".netrc" or name == ".pgpass"
end

M.server = {
	root_dir = function(buf, on_dir)
		-- Only project files: query results, and settings and keys that hold secrets, stay on this machine.
		local name = vim.fs.basename(vim.api.nvim_buf_get_name(buf)):lower()
		local root = vim.bo[buf].buftype == "" and name ~= "" and vim.fs.root(buf, ".git")
		if root and vim.bo[buf].filetype ~= "dbout" and not name:match("%.dbout$") and not M.is_secret(name) then
			on_dir(root)
		end
	end,
	handlers = {
		-- Sent after the server starts, and on every sign-in, sign-out and error.
		didChangeStatus = function(_, status)
			if status.kind == "Normal" or status.kind == "Error" then
				set_inline(status.kind == "Normal")
			end
		end,
	},
	on_exit = function() vim.schedule(function() set_inline(false) end) end,
}

return M
