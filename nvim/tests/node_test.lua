-- Node's built-in runner: discovery, running from the tree, names, subtests, loops and broken files.
vim.opt.rtp:prepend(vim.fn.getcwd() .. "/nvim")
for _, plugin in ipairs({ "neotest", "nvim-nio", "plenary.nvim", "neotest-vitest" }) do
	vim.opt.rtp:append(vim.fn.stdpath("data") .. "/lazy/" .. plugin)
end
vim.opt.rtp:append(vim.fn.stdpath("data") .. "/site") -- parsers
local dir = vim.uv.fs_realpath(vim.fn.fnamemodify(vim.fn.tempname(), ":h")) .. "/node"
local function write(name, text)
	vim.fn.mkdir(vim.fs.dirname(dir .. "/" .. name), "p")
	vim.fn.writefile(vim.split(text, "\n"), dir .. "/" .. name)
	return dir .. "/" .. name
end
write("package.json", '{ "type": "module", "devDependencies": { "vitest": "1" } }')
local main = write("test/main.test.mjs", [[
import test, { describe, it } from 'node:test';
import assert from 'node:assert/strict';
test('plain (a+b) / c', () => {});
test('it\'s broken', () => {
  const x = 1;
  assert.equal(x, 2);
});
describe('group', () => {
  it('works', () => {});
  it.skip('skipped', () => {});
});
for (const n of [1, 2, 3]) test(`loop ${n}`, () => { assert.ok(n !== 2); });
test('outer', async (t) => {
  await t.test('inner', () => {});
  await t.test('inner bad', () => { throw new Error('boom'); });
});]])
local broken = write("test/broken.mjs", "import test from 'node:test';\nimport './missing.mjs';\ntest('never', () => {});")
local other = write("test/other.test.mjs", "import { test } from 'vitest';\ntest('vitest', () => {});")

local node = require("util.node_test")
local vitest = require("util.testing").node_adapter("vitest")
local function files(adapter) return vim.tbl_map(adapter.is_test_file, { main, broken, other, dir .. "/package.json" }) end
assert(vim.deep_equal(files(node), { true, true, false, false }), vim.inspect(files(node)))
assert(vim.deep_equal(files(vitest), { false, false, true, false }), vim.inspect(files(vitest)))
assert(node.root(main) == dir)

local nio = require("nio")
-- Runs one position (or the file) and returns each result by position name.
local function run(path, name, strategy)
	local statuses, spec, results
	local task = nio.run(function()
		local tree = node.discover_positions(path)
		local target = tree
		for _, candidate in tree:iter_nodes() do
			if name and candidate:data().name == name then target = candidate end
		end
		assert(not name or target ~= tree, "Not discovered: " .. tostring(name))
		spec = node.build_spec({ tree = target, strategy = strategy })
		local process = nio.process.run({ cmd = spec.command[1], args = vim.list_slice(spec.command, 2), cwd = spec.cwd })
		process.stdout.read()
		process.result(false)
		results = node.results(spec, nil, target)
		statuses = {}
		for _, position in target:iter() do
			if results[position.id] then statuses[position.name] = results[position.id].status end
		end
	end, function(ok, err) if not ok then statuses = err end end)
	assert(vim.wait(20000, function() return statuses ~= nil end, 10), "Timed out: " .. tostring(task))
	assert(type(statuses) == "table", statuses)
	return statuses, spec, results
end
local function check(want, got) assert(vim.deep_equal(want, got), vim.inspect(got)) end

local all, _, results = run(main)
check({
	["plain (a+b) / c"] = "passed", ["it\\'s broken"] = "failed", group = "passed", works = "passed", skipped = "skipped",
	["loop ${n}"] = "failed", outer = "failed", inner = "passed", ["inner bad"] = "failed",
}, all)
for id, result in pairs(results) do
	if id:match("broken$") then
		assert(result.errors[1].line == 5 and result.errors[1].message:match("1 !== 2"), vim.inspect(result))
	end
end
check({ ["plain (a+b) / c"] = "passed" }, (run(main, "plain (a+b) / c")))
check({ ["it\\'s broken"] = "failed" }, (run(main, "it\\'s broken")))
check({ works = "passed" }, (run(main, "works")))
check({ group = "passed", works = "passed", skipped = "skipped" }, (run(main, "group")))
check({ ["loop ${n}"] = "failed" }, (run(main, "loop ${n}")))
check({ ["inner bad"] = "failed" }, (run(main, "inner bad")))
check({ ["broken.mjs"] = "failed" }, (run(broken)))
local _, spec = run(main, "works", "dap")
assert(spec.strategy.program == main and vim.tbl_contains(spec.strategy.runtimeArgs, "--test-name-pattern=^group works$"))
print("PASS: Node's built-in test runner")
