--- Popups the plugin shows: an error or info box that waits for a key, a
--- notice that waits for Enter, and a self-closing toast. All of them are
--- popup.nvim floats; this module only decides the text and the colours.
local M = {}

local LEVEL_HL = { error = "PopupError", warn = "PopupWarn", ok = "PopupOk", info = "PopupInfo" }
local TITLE = " git-gud "

--- @param level string|nil
--- @return string
local function group(level)
  return LEVEL_HL[level or "info"] or LEVEL_HL.info
end

--- Display width of the widest line.
local function widest(lines)
  local w = 0
  for _, l in ipairs(lines) do
    w = math.max(w, vim.api.nvim_strwidth(l))
  end
  return w
end

--- A centred float with a headline colour. `dismiss` runs after it closes.
--- @param lines string[]
--- @param opts { title?: string, level?: string, body_level?: string, dismiss?: fun(), keys?: string[] }
--- @return PopupFloat
local function boxed(lines, opts)
  local float = require "popup.float"
  local geometry = require "popup.geometry"
  local highlights = require "popup.highlights"
  local text = {}
  for _, l in ipairs(lines) do
    text[#text + 1] = " " .. l .. " "
  end
  local spans = { { row = 0, col_start = 0, col_end = -1, hl = group(opts.level) } }
  if opts.body_level and #text > 1 then
    for row = 1, #text - 1 do
      spans[#spans + 1] = { row = row, col_start = 0, col_end = -1, hl = group(opts.body_level) }
    end
  end
  local env = geometry.env()
  local rect = geometry.centered(env, math.max(widest(text), 24), #text)
  local f = float.open {
    rect = rect,
    lines = text,
    spans = spans,
    title = opts.title or TITLE,
    footer = { { " Enter", "PopupKey" }, { " close ", "PopupFooter" } },
    zindex = 80,
    winhl = highlights.winhl {
      { "NormalFloat", "PopupNormal" },
      { "FloatBorder", group(opts.level) },
      { "FloatTitle", group(opts.level) },
      { "FloatFooter", "PopupFooter" },
    },
  }
  local function close()
    float.close(f)
    if opts.dismiss then
      opts.dismiss()
    end
  end
  for _, lhs in ipairs(opts.keys or { "q", "<Esc>", "<CR>" }) do
    vim.keymap.set("n", lhs, close, { buffer = f.buf, nowait = true, silent = true, desc = "close" })
  end
  return f
end

--- Red headline, yellow detail: for something that went wrong. Stays until a key.
--- @param msg string newlines become separate lines
--- @param title string|nil
function M.error_popup(msg, title)
  return boxed(vim.split(msg, "\n"), { title = title, level = "error", body_level = "warn" })
end

--- Neutral box for "nothing to do", not a failure.
--- @param msg string
--- @param title string|nil
function M.info_popup(msg, title)
  return boxed(vim.split(msg, "\n"), { title = title, level = "info" })
end

--- Centred note that waits for Enter: something to read before carrying on,
--- like a trunk warning. `on_close` runs after Enter, straight away when there
--- is no UI so headless runs still reach it.
--- @param lines string[]
--- @param opts { title?: string, level?: string, on_close?: fun() }|nil
function M.notice(lines, opts)
  opts = opts or {}
  local on_close = opts.on_close or function() end
  if #vim.api.nvim_list_uis() == 0 then
    on_close()
    return
  end
  return boxed(lines, { title = opts.title, level = opts.level, dismiss = on_close, keys = { "<CR>" } })
end

--- Self-closing note in the bottom right corner. Non-focusable, so it never
--- takes the cursor from the diff that opened next to it.
--- @param lines string[]
--- @param opts { level?: string, timeout_ms?: integer }|nil
--- @return integer|nil win
function M.toast(lines, opts)
  if #vim.api.nvim_list_uis() == 0 then
    return nil
  end
  opts = opts or {}
  return require("popup.float").toast(lines, {
    timeout_ms = opts.timeout_ms or 5000,
    position = "bottom_right",
    winhl = "FloatBorder:" .. group(opts.level),
  })
end

--- A toast shown a moment after a diff opens, so lazydiff has its window up.
--- @param lines string[]
--- @param opts { level?: string, timeout_ms?: integer, wait_ms?: integer }|nil
function M.toast_after_open(lines, opts)
  opts = opts or {}
  vim.defer_fn(function()
    M.toast(lines, opts)
  end, opts.wait_ms or 250)
end

--- Word-wrap one sentence into lines no wider than `width` (default 72), because
--- list menus do not wrap.
--- @param text string
--- @param width integer|nil
--- @return string[]
function M.wrap(text, width)
  width = width or 72
  local lines, line = {}, ""
  for word in text:gmatch "%S+" do
    if line ~= "" and #line + 1 + #word > width then
      lines[#lines + 1] = line
      line = word
    else
      line = line == "" and word or (line .. " " .. word)
    end
  end
  if line ~= "" then
    lines[#lines + 1] = line
  end
  return lines
end

return M
