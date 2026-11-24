--- The main diff menu: smart rows first, then recent commits, in a popup.nvim
--- list menu. Space marks commits (two make a range, one is compared with
--- something), Enter acts on the marks or on the row under the cursor, and `t`
--- asks for a typed range or ref.
---
--- popup.list_menu paints once, so a mark closes the menu and opens it again
--- with the new marks and the cursor on the next row.
local dialogs = require "git-gud.dialogs"
local text = require "git-gud.text"
local ui = require "git-gud.ui"

local M = {}

local NOTE_WIDTH = 76

--- @class GitGudMenuSpec
--- @field state GitGudState
--- @field reason string why the menu is up
--- @field entries GitGudEntry[]
--- @field marks string[]|nil hashes of the marked commits
--- @field cursor string|nil hash or label to put the cursor on
--- @field on_text fun(text: string) a typed range or ref

--- What Enter would do right now, as header lines. Marks win over the row.
--- @param marks GitGudCommit[]
--- @return string[]
function M.status_lines(marks)
  if #marks == 2 then
    return { "B) Enter runs:  $ " .. text.range_cmd(text.pair_range(marks[1], marks[2])), "Space on a mark unmarks it." }
  elseif #marks == 1 then
    return {
      ("%s marked: Enter asks what to compare it with (C)."):format(marks[1].hash),
      "Space on a second commit makes a range (B). Space on this one unmarks it.",
    }
  end
  return { "Enter runs the row under the cursor. Space marks commits for a range or a compare." }
end

--- @param spec GitGudMenuSpec
--- @return GitGudCommit[] marked, table[] items
local function build_items(spec)
  local wanted = {}
  for _, h in ipairs(spec.marks or {}) do
    wanted[h] = true
  end
  local marked, actions, commits = {}, {}, {}
  for _, entry in ipairs(spec.entries) do
    if entry.kind == "commit" then
      local c = entry.commit
      local is_marked = wanted[c.hash] == true
      if is_marked then
        marked[#marked + 1] = c
      end
      commits[#commits + 1] = {
        id = c.hash,
        label = entry.label,
        hint = c.age,
        mark = is_marked,
        entry = entry,
      }
    else
      actions[#actions + 1] = { id = entry.label, label = "▸ " .. entry.label, hint = entry.cmd, entry = entry }
    end
  end
  return marked, { actions = actions, commits = commits }
end

--- @param spec GitGudMenuSpec
--- @param list { actions: table[], commits: table[] }
--- @param marked GitGudCommit[]
local function menu_spec(spec, list, marked, handlers)
  local header = {}
  for _, l in ipairs(ui.wrap(spec.reason, NOTE_WIDTH)) do
    header[#header + 1] = l
  end
  header[#header + 1] = ""
  for _, l in ipairs(M.status_lines(marked)) do
    header[#header + 1] = { text = l, level = #marked > 0 and "info" or nil }
  end
  local groups = {}
  if #list.actions > 0 then
    groups[#groups + 1] = { title = "Smart choices", items = list.actions }
  end
  if #list.commits > 0 then
    groups[#groups + 1] = { title = "Recent commits", hide_count = true, items = list.commits }
  end
  return {
    title = "git diff: what do you want to compare?",
    header = header,
    groups = groups,
    select_desc = "run / diff the marks",
    keys = {
      { key = "<Space>", desc = "mark a commit (two = range, one = compare)", fn = handlers.mark },
      { key = "<Tab>", desc = "mark a commit (same as Space)", fn = handlers.mark },
      { key = "t", desc = "type a range or a ref", fn = handlers.type },
    },
    on_select = handlers.select,
  }
end

--- Put the cursor on the item row after the one that was marked.
local function place_cursor(handle, spec_menu, hash)
  if not handle or not hash then
    return
  end
  local _, _, item_rows, items = require("popup.list_menu").build(spec_menu)
  for i, item in ipairs(items) do
    if item.id == hash then
      local row = item_rows[math.min(i + 1, #items)]
      pcall(vim.api.nvim_win_set_cursor, handle.win, { row, 0 })
      return
    end
  end
end

--- Open (or reopen) the menu.
--- @param spec GitGudMenuSpec
function M.open(spec)
  local marked, list = build_items(spec)
  local function reopen(marks, cursor)
    M.open(vim.tbl_extend("force", spec, { marks = marks, cursor = cursor }))
  end
  local hashes = vim.tbl_map(function(c)
    return c.hash
  end, marked)

  local handlers = {}
  function handlers.mark(item, close)
    if not item or item.entry.kind ~= "commit" then
      ui.toast({ "Only commit rows can be marked.", "Enter runs this row on its own." }, { level = "warn" })
      return
    end
    local next_marks = vim.deepcopy(hashes)
    local at = vim.fn.index(next_marks, item.id)
    if at >= 0 then
      table.remove(next_marks, at + 1)
    elseif #next_marks >= 2 then
      ui.toast({
        "You cannot pick a third commit.",
        ("%s and %s are already marked."):format(next_marks[1], next_marks[2]),
        "Enter uses them, or Space on a marked commit unmarks it.",
      }, { level = "error" })
      return
    else
      next_marks[#next_marks + 1] = item.id
    end
    close()
    reopen(next_marks, item.id)
  end

  function handlers.type(_, close)
    close()
    vim.schedule(function()
      vim.ui.input({ prompt = "git diff (a..b, a...b or a ref): " }, function(input)
        if input then
          spec.on_text(input)
        end
      end)
    end)
  end

  function handlers.select(item, close)
    close()
    vim.schedule(function()
      if #marked == 2 then
        dialogs.confirm_range {
          cwd = spec.state.cwd,
          a = marked[1],
          b = marked[2],
          back = function()
            reopen(hashes, nil)
          end,
        }
      elseif #marked == 1 then
        dialogs.compare(spec.state, marked[1])
      else
        local ok, err = pcall(item.entry.run)
        if not ok then
          ui.error_popup("diff failed.\n\n" .. tostring(err), " git diff ")
        end
      end
    end)
  end

  local lm = menu_spec(spec, list, marked, handlers)
  local handle = require("popup.list_menu").open(lm)
  place_cursor(handle, lm, spec.cursor)
  return handle
end

return M
