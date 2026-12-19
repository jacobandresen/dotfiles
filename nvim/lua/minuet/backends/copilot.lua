-- Minuet backend for the Copilot language server (util/copilot.lua decides when it is used).
local M = {}

local function client() return vim.lsp.get_clients({ bufnr = 0, name = "copilot" })[1] end

-- What is left to insert at the cursor: Copilot replaces a range around it, minuet only inserts.
local function at_cursor(item, line, row, col, encoding)
	local first, last = item.range.start, item.range["end"]
	if first.line ~= row or last.line ~= row then
		return nil
	end
	local before = line:sub(vim.str_byteindex(line, encoding, first.character, false) + 1, col)
	local after = line:sub(col + 1, vim.str_byteindex(line, encoding, last.character, false))
	local text = item.insertText:gsub("\r\n", "\n")
	if not vim.startswith(text, before) or not vim.endswith(text:sub(#before + 1), after) then
		return nil
	end
	text = text:sub(#before + 1, #text - #after)
	return text ~= "" and text or nil
end

-- What is still left of an answer after typing on while it was on its way; nil when that went elsewhere.
function M.remaining(text, line, col, now, now_col)
	local typed = now:sub(col + 1, now_col)
	if now_col < col or now ~= line:sub(1, col) .. typed .. line:sub(col + 1) or not vim.startswith(text, typed) then
		return nil
	end
	return #text > #typed and text:sub(#typed + 1) or nil
end

function M.is_available() return client() ~= nil end

function M.complete(context, callback)
	local copilot = client()
	if not copilot then -- a buffer Copilot does not read, such as .env
		return require("minuet.backends.openai_fim_compatible").complete(context, callback)
	end
	local buf = vim.api.nvim_get_current_buf()
	local row, col = unpack(vim.api.nvim_win_get_cursor(0))
	local line = vim.api.nvim_get_current_line()
	local params = vim.lsp.util.make_position_params(0, copilot.offset_encoding)
	params.textDocument.version = vim.lsp.util.buf_versions[buf]
	params.context = { triggerKind = 2 }
	params.formattingOptions = { tabSize = vim.fn.shiftwidth(), insertSpaces = vim.bo.expandtab }
	copilot:request("textDocument/inlineCompletion", params, function(_, result)
		if vim.api.nvim_get_current_buf() ~= buf or vim.api.nvim_win_get_cursor(0)[1] ~= row then
			return callback({})
		end
		local now, now_col = vim.api.nvim_get_current_line(), vim.api.nvim_win_get_cursor(0)[2]
		callback(vim.iter(result and result.items or {})
			:map(function(item)
				local text = at_cursor(item, line, row - 1, col, copilot.offset_encoding)
				return text and M.remaining(text, line, col, now, now_col)
			end)
			:totable())
	end, buf)
end

return M
