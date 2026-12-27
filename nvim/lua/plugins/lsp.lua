local low_ram = (vim.uv.get_total_memory() or 0) < 12 * 1024 ^ 3

local function roslyn_needs_mason()
  local mason_bin = vim.fn.stdpath("data") .. "/mason/bin/roslyn-language-server"
  return vim.fn.executable("roslyn-language-server") ~= 1 and vim.fn.executable(mason_bin) ~= 1
end

-- TypeScript 7+ uses its native `tsc --lsp` server; older projects and plain JS use vtsls.
local function is_native_ts(path)
  local dir = vim.fs.root(path, "node_modules/typescript/package.json")
  local pkg = dir and require("util.project").json(dir .. "/package.json")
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
    opts = function(_, opts)
      opts.diagnostics = vim.tbl_extend("force", opts.diagnostics or {}, { virtual_text = false })
      opts.inlay_hints = vim.tbl_extend("force", opts.inlay_hints or {}, { enabled = false })
      opts.servers = opts.servers or {}
      opts.servers["*"] = opts.servers["*"] or {}
      opts.servers["*"].keys = vim.list_extend(opts.servers["*"].keys or {}, {
        { "<leader>cL", "<cmd>lsp restart<cr>", desc = "Restart LSP" },
      })

      local servers = {
        gopls = {},
        eslint = {},
        biome = {},
        clangd = { cmd = clangd_cmd },
        helm_ls = { settings = { ["helm-ls"] = { yamlls = { path = "yaml-language-server" } } } },
        docker_language_server = {},
        roslyn_ls = {
          mason = roslyn_needs_mason(),
          before_init = function() end,
          settings = {
            ["csharp|inlay_hints"] = {
              csharp_enable_inlay_hints_for_implicit_object_creation = true,
              csharp_enable_inlay_hints_for_implicit_variable_types = true,
              csharp_enable_inlay_hints_for_lambda_parameter_types = true,
              csharp_enable_inlay_hints_for_types = true,
              dotnet_enable_inlay_hints_for_indexer_parameters = true,
              dotnet_enable_inlay_hints_for_literal_parameters = true,
              dotnet_enable_inlay_hints_for_object_creation_parameters = true,
              dotnet_enable_inlay_hints_for_other_parameters = true,
              dotnet_enable_inlay_hints_for_parameters = true,
              dotnet_suppress_inlay_hints_for_parameters_that_differ_only_by_suffix = true,
              dotnet_suppress_inlay_hints_for_parameters_that_match_argument_name = true,
              dotnet_suppress_inlay_hints_for_parameters_that_match_method_intent = true,
            },
            ["csharp|code_lens"] = {
              dotnet_enable_references_code_lens = false,
              dotnet_enable_tests_code_lens = true,
            },
            ["csharp|completion"] = {
              dotnet_show_completion_items_from_unimported_namespaces = true,
              dotnet_show_name_completion_suggestions = true,
            },
            ["csharp|background_analysis"] = {
              dotnet_compiler_diagnostics_scope = "openFiles",
              dotnet_analyzer_diagnostics_scope = "openFiles",
            },
            ["csharp|symbol_search"] = {
              dotnet_search_reference_assemblies = true,
            },
          },
        },
        rust_analyzer = { enabled = false },
        omnisharp = { enabled = false },
        csharp_ls = { enabled = false },
        tsc = { enabled = true, mason = false, root_dir = ts_root_dir("tsc", true) },
      }
      for name, cfg in pairs(servers) do
        opts.servers[name] = vim.tbl_extend("force", opts.servers[name] or {}, cfg)
      end
      opts.servers.vtsls = vim.tbl_extend("force", opts.servers.vtsls or {}, {
        enabled = true,
        root_dir = ts_root_dir("vtsls", false),
      })
    end,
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
