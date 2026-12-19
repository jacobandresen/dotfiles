return { low_ram = (vim.uv.get_total_memory() or 0) < 12 * 1024 ^ 3 }
