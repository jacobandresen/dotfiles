-- .NET tests: discovery, filters, TRX results and build errors. No .NET SDK needed.
vim.opt.rtp:prepend(vim.fn.getcwd() .. "/nvim")
for _, plugin in ipairs({ "neotest", "nvim-nio", "plenary.nvim" }) do
  vim.opt.rtp:append(vim.fn.stdpath("data") .. "/lazy/" .. plugin)
end
vim.opt.rtp:append(vim.fn.stdpath("data") .. "/site") -- parsers
local adapter = require("util.dotnet_test")
local dir = vim.uv.fs_realpath(vim.fn.fnamemodify(vim.fn.tempname(), ":h")) .. "/dotnet"
local function write(name, text)
  vim.fn.mkdir(vim.fs.dirname(dir .. "/" .. name), "p")
  vim.fn.writefile(vim.split(text, "\n"), dir .. "/" .. name)
  return dir .. "/" .. name
end
local function eq(want, got, what)
  assert(vim.deep_equal(want, got), (what or "") .. ": wanted " .. vim.inspect(want) .. ", got " .. vim.inspect(got))
end
write("All.slnx", "<Solution />")
local csproj = write("tests/Tests.csproj", '<Project Sdk="Microsoft.NET.Sdk" />')
local braces = write("tests/Braces.cs", [[
namespace Shop.Tests
{
    public class Outer
    {
        public class Inner
        {
            [Test]
            public void Nested() { }
        }
        [TestCase(1)]
        [TestCase(2)]
        public void Sums(int a)
        {
            Assert.That(a, Is.EqualTo(1));
        }
        private void Helper() { }
    }
}]])
local scoped = write("tests/Scoped.cs", [[
using Xunit;
namespace Shop.Deep;
public class Cases
{
    [Xunit.FactAttribute]
    public async Task Named() { }
    [Obsolete]
    public void NotATest() { }
}]])
local plain = write("tests/Plain.cs", "public class Plain { [Obsolete] public void Test() { } }")
eq({ true, true, false, false }, vim.tbl_map(adapter.is_test_file, { braces, scoped, plain, csproj }))
eq(dir, adapter.root(braces))
eq(30, adapter.descendant("Shop.Tests.Integration", " 9 1 Shop.Tests.Inte\n 10 1 nvim\n 20 10 dotnet\n 30 20 Shop.Tests.Inte\n", 10), "Only own processes")
eq(nil, adapter.descendant("Shop.Tests", " 9 1 Shop.Tests\n 10 1 nvim\n", 10))

local function async(body)
  local done, failure
  require("nio").run(body, function(ok, err) done, failure = true, not ok and err or nil end)
  assert(vim.wait(10000, function() return done end, 10), "Timed out")
  assert(not failure, failure)
end
async(function()
  local function names(tree)
    local found = {}
    for _, position in tree:iter() do
      if position.type == "test" then found[#found + 1] = position.full_name end
    end
    table.sort(found)
    return found
  end
  local function node(tree, name)
    for _, candidate in tree:iter_nodes() do
      if candidate:data().name == name then return candidate end
    end
  end
  local function filter(tree)
    local specs = adapter.build_spec({ tree = tree })
    eq(1, #specs)
    eq(dir .. "/tests", specs[1].cwd)
    return specs[1].command[#specs[1].command]
  end
  local tree = adapter.discover_positions(braces)
  eq({ "Shop.Tests.Outer+Inner.Nested", "Shop.Tests.Outer.Sums" }, names(tree))
  eq({ "Shop.Deep.Cases.Named" }, names(adapter.discover_positions(scoped)))
  eq("FullyQualifiedName~Shop.Tests.Outer.|FullyQualifiedName~Shop.Tests.Outer+Inner.", filter(tree), "File")
  eq("FullyQualifiedName~Shop.Tests.Outer.Sums", filter(node(tree, "Sums")), "NUnit cases")
  eq("FullyQualifiedName=Shop.Tests.Outer+Inner.Nested", filter(node(tree, "Nested")), "One test")
  local debug_spec = adapter.build_spec({ tree = node(tree, "Nested"), strategy = "dap" })[1]
  assert(type(debug_spec.strategy) == "function" and debug_spec.env.VSTEST_HOST_DEBUG == "1")

  local function case(id, name, outcome, output)
    return ('<UnitTestResult testId="%s" testName="%s" outcome="%s">%s</UnitTestResult>'):format(id, name, outcome, output or ""),
      ('<UnitTest name="%s" id="%s"><TestMethod className="%s" name="%s" /></UnitTest>'):format(name, id,
        name == "Nested" and "Shop.Tests.Outer+Inner" or "Shop.Tests.Outer", name)
  end
  local r1, d1 = case("1", "Sums(1)", "Passed")
  local r2, d2 = case("2", "Sums(2)", "Failed", "<Output><ErrorInfo><Message>Expected: 1</Message><StackTrace>at X in "
    .. braces .. ":line 14</StackTrace></ErrorInfo></Output>")
  local r3, d3 = case("3", "Nested", "NotExecuted")
  local results = adapter.parse("<TestRun><Results>" .. r1 .. r2 .. r3 .. "</Results><TestDefinitions>" .. d1 .. d2 .. d3 .. "</TestDefinitions></TestRun>", tree)
  local sums, nested = results[node(tree, "Sums"):data().id], results[node(tree, "Nested"):data().id]
  eq({ "failed", "skipped" }, { sums.status, nested.status })
  eq({ { message = "Expected: 1", line = 13 } }, sums.errors)

  local output = write("output", braces .. "(5,9): error CS1002: ; expected [" .. csproj .. "]")
  local failed = adapter.results({ context = { results = dir .. "/none.trx" } }, { output = output }, tree)
  eq("failed", failed[braces].status, "Build error")
  eq(5, vim.fn.getqflist()[1].lnum)
end)
print("PASS: .NET test discovery, filters, results and build errors")
