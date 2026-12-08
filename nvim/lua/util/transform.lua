-- Text transformations (JSON, URL, HTML, Base64) applied to the visual
-- selection or the whole buffer. Only JSON shells out to jq; URL, HTML and
-- Base64 run in-process on Neovim 0.12's Lua runtime.
local M = {}

local html_entities = { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;", ["'"] = "&#x27;" }
local html_named = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'" }

local function jq(...)
  local args = { "jq", ... }
  return function(s)
    local res = vim.system(args, { stdin = s, text = true }):wait()
    if res.code ~= 0 then return nil, vim.trim(res.stderr ~= "" and res.stderr or res.stdout) end
    return (res.stdout:gsub("\n$", ""))
  end
end

M.transformations = {
  { name = "JSON Prettify", fn = jq(".") },
  { name = "JSON Minify", fn = jq("-c", ".") },
  { name = "JSON Escape", fn = jq("-Rs", ".") },
  { name = "JSON Unescape", fn = jq("-r", ".") },
  { name = "URL Encode", fn = function(s) return vim.uri_encode(s, "rfc2396") end },
  { name = "URL Decode", fn = vim.uri_decode },
  { name = "HTML Escape", fn = function(s) return (s:gsub("[&<>\"']", html_entities)) end },
  {
    name = "HTML Unescape",
    fn = function(s)
      return (s:gsub("&(#?x?[%w]+);", function(e)
        if html_named[e] then return html_named[e] end
        local hex = e:match("^#[xX](%x+)$")
        local code = hex and tonumber(hex, 16) or tonumber(e:match("^#(%d+)$"))
        return code and vim.fn.nr2char(code) or ("&" .. e .. ";")
      end))
    end,
  },
  { name = "Base64 Encode", fn = vim.base64.encode },
  {
    name = "Base64 Decode",
    fn = function(s)
      local ok, out = pcall(vim.base64.decode, (s:gsub("%s+", "")))
      if not ok then return nil, out end
      return out
    end,
  },
}

local function capture()
  local mode = vim.fn.mode()
  if mode == "\22" then
    vim.cmd("normal! \27")
    return vim.notify("Transforms need a character or line selection; block selections are not supported", vim.log.levels.WARN)
  end
  local text, range
  if mode == "v" or mode == "V" then
    local p1, p2 = vim.fn.getpos("v"), vim.fn.getpos(".")
    local region = vim.fn.getregionpos(p1, p2, { type = mode, exclusive = false })
    local s, e = region[1][1], region[#region][2]
    range = { s[2] - 1, math.max(0, s[3] - 1), e[2] - 1, e[3] }
    text = table.concat(vim.fn.getregion(p1, p2, { type = mode, exclusive = false }), "\n")
    vim.cmd("normal! \27")
  else
    text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  end
  if not vim.bo.modifiable then
    return vim.notify("This buffer is read-only; switch to Edit mode before transforming", vim.log.levels.WARN)
  end
  if text == "" then
    return vim.notify("No text to transform", vim.log.levels.WARN)
  end
  return { buf = vim.api.nvim_get_current_buf(), tick = vim.b.changedtick, text = text, range = range }
end

local function apply(fn, snapshot)
  local buf, range = snapshot.buf, snapshot.range
  if not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_buf_is_loaded(buf) then
    return vim.notify("The transform buffer was closed", vim.log.levels.WARN)
  end
  if vim.api.nvim_buf_get_changedtick(buf) ~= snapshot.tick then
    return vim.notify("The buffer changed while choosing a transform; select it again", vim.log.levels.WARN)
  end
  if not vim.bo[buf].modifiable then
    return vim.notify("The transform buffer is now read-only", vim.log.levels.WARN)
  end
  local result, err = fn(snapshot.text)
  if not result then
    return vim.notify("Transform failed: " .. tostring(err), vim.log.levels.ERROR)
  end
  local lines = vim.split(result, "\n", { plain = true })
  if range then
    vim.api.nvim_buf_set_text(buf, range[1], range[2], range[3], range[4], lines)
  else
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  end
end

function M.pick()
  local snapshot = capture()
  if not snapshot then return end
  vim.ui.select(M.transformations, {
    prompt = "Transform",
    format_item = function(t) return t.name end,
  }, function(choice)
    if choice then apply(choice.fn, snapshot) end
  end)
end

return M
