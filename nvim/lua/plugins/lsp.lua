local project = require("util.project")
local low_ram = (vim.uv.get_total_memory() or 0) < 12 * 1024 ^ 3

-- TypeScript 7+ uses its native `tsc --lsp` server; older projects and plain JS use vtsls.
local function is_native_ts(path)
  local dir = vim.fs.root(path, "node_modules/typescript/package.json")
  local pkg = dir and project.json(dir .. "/package.json")
  local major = pkg and pkg.version and tonumber(pkg.version:match("^%d+"))
  return major ~= nil and major >= 7
end

local function ts_root_dir(server, native)
  return function(buf, on_dir)
    if is_native_ts(vim.api.nvim_buf_get_name(buf)) ~= native then return end
    local path = vim.api.nvim_get_runtime_file("lsp/" .. server .. ".lua", false)[1]
    local upstream = path and dofile(path).root_dir
    if upstream then return upstream(buf, on_dir) end
    on_dir(vim.fs.root(buf, { "tsconfig.json", "package.json", ".git" }) or vim.fn.getcwd())
  end
end

local clangd_cmd = {
  "clangd", "--offset-encoding=utf-16", "--header-insertion=iwyu",
  "--background-index", "--clang-tidy", "--completion-style=detailed",
}
if low_ram then table.insert(clangd_cmd, "-j=2") end

return {
  {
    "mason-org/mason.nvim",
    opts = {
      ensure_installed = {
        "rust-analyzer",
        "netcoredbg",
        "codelldb",
        "js-debug-adapter",
        "prettier",
        "clang-format",
        "goimports",
        "csharpier",
      },
    },
  },

  { "towolf/vim-helm", ft = "helm" },

  {
    "neovim/nvim-lspconfig",
    opts = {
      diagnostics = { virtual_text = false },
      inlay_hints = { enabled = false },
      servers = {
        ["*"] = { keys = { { "<leader>cL", "<cmd>lsp restart<cr>", desc = "Restart LSP" } } },
        gopls = {},
        eslint = {},
        biome = {},
        clangd = { cmd = clangd_cmd },
        helm_ls = { settings = { ["helm-ls"] = { yamlls = { path = "yaml-language-server" } } } },
        docker_language_server = {},
        roslyn_ls = {
          mason = not project.installed("roslyn-language-server"),
          before_init = function() end,
          settings = {
            ["csharp|code_lens"] = {
              dotnet_enable_references_code_lens = false,
              dotnet_enable_tests_code_lens = true,
            },
            ["csharp|background_analysis"] = {
              dotnet_compiler_diagnostics_scope = "openFiles",
              dotnet_analyzer_diagnostics_scope = "openFiles",
            },
          },
        },
        rust_analyzer = { enabled = false }, -- rustaceanvim runs it
        omnisharp = { enabled = false },
        csharp_ls = { enabled = false },
        tsc = { enabled = true, mason = false, root_dir = ts_root_dir("tsc", true) },
        vtsls = { root_dir = ts_root_dir("vtsls", false) },
      },
    },
  },

  {
    "mrcjkb/rustaceanvim",
    ft = { "rust" },
    keys = {
      {
        "<leader>rc",
        function() require("snacks").terminal.open({ "cargo", "clippy" }, { cwd = LazyVim.root(), auto_close = false }) end,
        ft = "rust",
        desc = "Cargo Clippy",
      },
    },
    config = function()
      vim.g.rustaceanvim = {
        dap = { autoload_configurations = false },
        server = {
          default_settings = {
            ["rust-analyzer"] = {
              check = { command = "check" },
              procMacro = { enable = true },
            },
          },
        },
      }
    end,
  },
}
