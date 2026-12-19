-- Neotest adapter for Node's built-in runner (node:test). Results are matched to tests by source line.
local M = { name = "Node" }
local here = vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))
local extensions = { js = true, mjs = true, cjs = true, ts = true, mts = true, cts = true }

function M.filter_dir(...) return require("util.testing").filter_dir(...) end

function M.root(path) return vim.fs.root(path, { "package.json", ".git" }) end

function M.is_test_file(path)
	if not path or not extensions[path:match("%.([^./]+)$") or ""] then
		return false
	end
	local file = io.open(path, "r")
	if not file then
		return false
	end
	local head = file:read(16384) or ""
	file:close()
	return head:find("from%s*['\"]node:test['\"]") ~= nil or head:find("require%(%s*['\"]node:test['\"]") ~= nil
end

-- Names keep their quotes in the source; a template's ${...} stays as written.
function M.build_position(path, source, captured)
	local kind = captured["test.name"] and "test" or "namespace"
	local name = vim.treesitter.get_node_text(captured[kind .. ".name"], source)
	return { type = kind, path = path, name = name:sub(2, -2), range = { captured[kind .. ".definition"]:range() } }
end

local function calls(kind, names)
	local arguments = "arguments: (arguments . [(string) (template_string)] @" .. kind .. ".name)"
	return ([[
		(call_expression function: (identifier) @_f (#any-of? @_f %s) %s) @%s.definition
		(call_expression function: (member_expression object: (identifier) @_f (#any-of? @_f %s)
			property: (property_identifier) @_p (#any-of? @_p "only" "skip" "todo")) %s) @%s.definition
	]]):format(names, arguments, kind, names, arguments, kind)
end

local query = calls("test", '"test" "it"') .. calls("namespace", '"describe" "suite"') .. [[
	(call_expression function: (member_expression object: (identifier) property: (property_identifier) @_p (#eq? @_p "test"))
		arguments: (arguments . [(string) (template_string)] @test.name)) @test.definition
]]

function M.discover_positions(path)
	return require("neotest.lib").treesitter.parse_positions(path, query, {
		nested_tests = true,
		build_position = "require('util.node_test').build_position",
	})
end

-- A regular expression for a name as written in the source.
local function pattern(name)
	name = name:gsub("%${[^}]*}", "\1"):gsub("\\.", "\2")
	name = name:gsub("[%^%$%.%*%+%?%(%)%[%]{}|/\\]", "\\%0")
	return (name:gsub("\1", ".*"):gsub("\2", ".+"))
end

function M.build_spec(args)
	local position = args.tree:data()
	local files, names = {}, {}
	for _, node in args.tree:iter() do
		if node.type == "file" then
			files[#files + 1] = node.path
		end
	end
	if #files == 0 then
		files = { position.path }
		local node = args.tree
		while node and node:data().type ~= "file" do
			-- Subtests only run from inside their test, so the outermost test is run.
			if node:data().type == "test" then
				names = {}
				position = node:data()
			end
			table.insert(names, 1, pattern(node:data().name))
			node = node:parent()
		end
	end

	local results = require("neotest.async").fn.tempname()
	require("neotest.lib").files.write(results, "")
	local options = {
		"--test-reporter=spec", "--test-reporter-destination=stdout",
		"--test-reporter=" .. here .. "/node_test_reporter.mjs", "--test-reporter-destination=" .. results,
	}
	if #names > 0 then
		options[#options + 1] = "--test-name-pattern=^" .. table.concat(names, " ") .. (position.type == "test" and "$" or " ")
	end
	vim.list_extend(options, args.extra_args or {})
	local cwd = M.root(position.path)
	local lines, stop = require("neotest.lib").files.stream_lines(results)
	local spec = {
		command = vim.iter({ "node", "--test", options, files }):flatten():totable(),
		cwd = cwd,
		context = { results = results, stop = stop },
		stream = function()
			return function() return M.parse(lines(), args.tree) end
		end,
	}
	if args.strategy == "dap" then
		-- Without --test the file runs in the debugged process itself.
		spec.strategy = {
			name = "Debug Node tests", type = "pwa-node", request = "launch", cwd = cwd,
			runtimeExecutable = "node", runtimeArgs = options, program = files[1],
			console = "integratedTerminal", internalConsoleOptions = "neverOpen",
		}
	end
	return spec
end

-- Neotest results for the reporter's lines.
function M.parse(lines, tree)
	local ids, results = {}, {}
	for _, position in tree:iter() do
		if position.range and position.type ~= "file" then
			ids[position.path .. ":" .. position.range[1] + 1] = position.id
		end
	end
	for _, line in ipairs(lines) do
		local ok, event = pcall(vim.json.decode, line, { luanil = { object = true } })
		if ok then
			local id = ids[(event.file or "") .. ":" .. (event.line or 0)]
			-- A failure outside every known test, such as a file that does not load, fails the file or selection.
			if not id and event.status == "failed" then
				local file = event.file and tree:get_key(event.file)
				id = (file or tree):data().id
			end
			local seen = id and results[id]
			-- Tests made in a loop share one line: one failure fails it.
			if id and not (seen and (seen.status == "failed" or event.status == "skipped")) then
				local errors
				if event.status == "failed" then
					local at = event.stack and event.file
						and event.stack:match(vim.pesc(event.file) .. ":(%d+)")
					errors = { { message = event.message, line = (tonumber(at) or event.line or 1) - 1 } }
				end
				results[id] = {
					status = event.status,
					errors = errors,
					short = ("%s: %s (%.0f ms)%s"):format(event.name, event.status, event.ms or 0,
						errors and "\n" .. (event.stack or event.message) or ""),
				}
			end
		end
	end
	return results
end

function M.results(spec, _, tree)
	spec.context.stop()
	return M.parse(vim.split(require("neotest.lib").files.read(spec.context.results), "\n", { trimempty = true }), tree)
end

return M
