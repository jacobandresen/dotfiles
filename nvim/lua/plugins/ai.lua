-- This config's directory (nvim/): the pi theme lives in it.
local config = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h:h:h")

local function ollama_model()
	local dir = vim.env.PI_CODING_AGENT_DIR or (vim.env.HOME .. "/.pi/agent")
	local path = dir .. "/settings.json"
	local reason
	local ok, lines = pcall(vim.fn.readfile, path)
	if ok then
		local decoded_ok, settings = pcall(vim.json.decode, table.concat(lines, "\n"))
		if not decoded_ok or type(settings) ~= "table" or vim.islist(settings) then
			reason = "expected a JSON object"
		elseif settings.defaultProvider == "ollama" then
			if type(settings.defaultModel) == "string" and settings.defaultModel:match("%S") then
				return settings.defaultModel
			end
			reason = "Ollama defaultModel must be a nonempty string"
		end
	else
		reason = "could not read settings"
	end
	if reason then
		vim.schedule(function()
			vim.notify_once("Inline AI: " .. path .. ": " .. reason .. "; using mellum.", vim.log.levels.WARN)
		end)
	end
	return "mellum"
end

local function ollama_endpoint()
	local host = vim.env.OLLAMA_HOST or "http://127.0.0.1:11434"
	if not host:match("^https?://") then
		host = "http://" .. host
	end
	return host:gsub("/+$", "") .. "/v1/completions"
end

local low_ram = require("util.host").low_ram

return {
	-- Inline AI ghost text from GitHub Copilot when signed in (util/copilot.lua), else
	-- fill-in-the-middle from the active local Ollama model configured for pi
	-- (`make use-model`), so one model stays resident.
	-- Snappiness comes from: model kept hot, streaming, short context,
	-- low max tokens, tight debounce/throttle. <A-j>/<A-k> are LazyVim's — untouched.
	{
		"milanglacier/minuet-ai.nvim",
		event = "InsertEnter",
		-- Completion loads while idle after startup: neither startup nor the first insert waits for it.
		init = function()
			LazyVim.on_very_lazy(function()
				vim.defer_fn(function()
					require("lazy").load({ plugins = { "blink.cmp", "minuet-ai.nvim" } })
					-- Creates the providers and scans the snippets, as the first keystroke would.
					vim.defer_fn(function() require("blink.cmp.sources.lib").get_enabled_providers("default") end, 50)
				end, 300)
			end)
		end,
		config = function(_, opts)
			opts.provider = require("util.copilot").provider()
			require("minuet").setup(opts)
			-- Buffers opened before the first insert missed minuet's FileType hook.
			local group = require("minuet.virtualtext").augroup
			for _, buf in ipairs(vim.api.nvim_list_bufs()) do
				if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype ~= "" then
					vim.api.nvim_buf_call(buf, function()
						vim.api.nvim_exec_autocmds("FileType", { group = group, pattern = vim.bo.filetype })
					end)
				end
			end
		end,
		opts = {
			notify = "error",
			n_completions = 1,
			-- characters of code around the cursor (~600 tokens)
			context_window = 2048,
			context_ratio = 0.75,
			throttle = 250,
			debounce = 100,
			request_timeout = 5,
			add_single_line_entry = true,
			provider_options = {
				openai_fim_compatible = {
					api_key = "TERM", -- unused by Ollama; any env var name passes minuet's check
					name = "Ollama",
					end_point = ollama_endpoint(),
					model = ollama_model(),
					optional = {
						max_tokens = 48, -- a few lines; streams in, so latency stays low
						top_p = 0.9,
					},
					-- minuet sends the text before the cursor as the prompt and the text after
					-- it as the suffix; the active model's Modelfile turns that into FIM.
				},
			},
			virtualtext = {
				auto_trigger_ft = { "*" },
				auto_trigger_ignore_ft = {
					"bigfile",
					"snacks_picker_input",
					"snacks_picker_list",
					"oil",
					"minifiles",
					"DressingInput",
					"gitcommit",
					"markdown",
				},
				keymap = {
					-- accept whole completion
					accept = "<A-a>",
					-- accept one line
					accept_line = "<A-l>",
					-- accept the next word
					accept_word = "<A-w>",
					-- accept n lines (prompts for a number)
					accept_n_lines = "<A-z>",
					-- cycle to the previous / next completion, or invoke one manually
					prev = "<A-[>",
					next = "<A-]>",
					dismiss = "<A-e>",
				},
			},
		},
	},

	{
		-- Task workspaces for coding agents (latest main), run with pi on its own default, a
		-- local Ollama model (mellum, or ministral on 8 GB hosts).
		-- Ollama serves one request at a time (OLLAMA_NUM_PARALLEL=1, ollama/ollama.env): the agents
		-- take turns, which is faster overall than splitting the GPU between parallel slots.
		"jacobandresen/taskbay.nvim",
		lazy = false,
		dependencies = { "folke/snacks.nvim" },
		init = function() vim.env.PI_SKIP_VERSION_CHECK = "1" end, -- as in .zshrc, for Neovim started elsewhere
		opts = {
			max_agents = low_ram and 1 or 3,
			startup_agent = false,
			state_dir = vim.fn.stdpath("state") .. "/pi-issues", -- keeps workspaces started before the rename
			pi = { args = { "--theme", config .. "/themes/pi-tokyo-night-storm.json", "--use-theme", "tokyo-night-storm" } },
		},
	},
}
