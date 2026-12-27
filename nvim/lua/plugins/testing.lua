return {
  {
    "nvim-neotest/neotest",
    lazy = true,
    dependencies = {
      "nvim-neotest/nvim-nio",
      "nvim-treesitter/nvim-treesitter",
      "nvim-neotest/neotest-python",
      "marilari88/neotest-vitest",
      "nvim-neotest/neotest-jest",
      "thenbe/neotest-playwright",
      "mrcjkb/rustaceanvim",
      "nvim-lua/plenary.nvim",
    },
    keys = {
      { "<leader>ts", function() require("util.testing").toggle_summary() end, desc = "Toggle Test Summary" },
      { "<leader>tr", function() require("util.testing").run() end, desc = "Run Nearest Test" },
      { "<leader>tt", function() require("util.testing").run(vim.api.nvim_buf_get_name(0)) end, desc = "Run Test File" },
      { "<leader>tl", function() require("neotest").run.run_last() end, desc = "Rerun Last Test" },
      { "<leader>td", function() require("util.testing").run(nil, "dap") end, desc = "Debug Nearest Test" },
      { "<leader>tS", function() require("util.testing").stop() end, desc = "Stop Test Run" },
      { "<leader>to", function() require("util.testing").output() end, desc = "Test Output" },
      { "<leader>tO", function() require("neotest").output_panel.toggle() end, desc = "Toggle Test Output Panel" },
      { "]t", function() require("neotest").jump.next({ status = "failed" }) end, desc = "Next Failed Test" },
      { "[t", function() require("neotest").jump.prev({ status = "failed" }) end, desc = "Prev Failed Test" },
    },
    opts = function()
      local testing = require("util.testing")
      local python = require("neotest-python")({
        args = function(runner) return runner == "pytest" and { "-vv", "-s" } or {} end,
      })
      python.name = "Python"
      python.filter_dir = testing.filter_dir
      return {
        consumers = {
          workspace = testing.consumer,
        },
        adapters = {
          require("util.dotnet_test"),
          python,
          testing.node_adapter("vitest"),
          testing.node_adapter("jest"),
          testing.playwright_adapter(),
          require("util.node_test"),
          testing.rust_adapter(),
        },
        discovery = { concurrent = 2, filter_dir = testing.discovery_filter_dir },
        summary = {
          animated = false,
          count = true,
          open = testing.open_summary,
          mappings = {
            run = { "r", "<leader>tr" },
            stop = { "u", "<leader>tS" },
            output = { "o", "<leader>to" },
          },
        },
        output = { enabled = true, open_on_run = false },
        output_panel = { enabled = true, open = "botright split | resize 12" },
        floating = { border = "rounded", max_width = 0.85, max_height = 0.75 },
        status = { signs = true, virtual_text = false },
        quickfix = { open = false },
      }
    end,
    config = function(_, opts)
      -- Keep output chunks ordered so line-based adapters (Rust) never parse interleaved writes.
      require("nio").uv.fs_write = function(...)
        local written, err = vim.uv.fs_write(...)
        return err, written
      end
      require("neotest").setup(opts)
    end,
  },
}
