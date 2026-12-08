--- Resolve one conflicted file hunk by hunk: keep ours, theirs or both, undo the
--- last pick, edit the file, mark it resolved. Every pick re-reads the file and
--- refuses when it changed since the list was drawn.
local conflict = require "git-gud.git.conflict"
local M = {}

local function rows(hunks)
  local out = {}
  for _, h in ipairs(hunks) do
    out[#out + 1] = {
      id = "hunk-" .. h.index,
      label = ("conflict %d · lines %d-%d"):format(h.index, h.first, h.last),
      hint = ("ours %d · theirs %d lines"):format(#h.ours, #h.theirs),
      hl = "warn",
      data = { index = h.index },
    }
  end
  return out
end

local function preview(h)
  local lines = { "<<<<<<< HEAD side" }
  vim.list_extend(lines, h.ours)
  if h.base then
    lines[#lines + 1] = "||||||| base"
    vim.list_extend(lines, h.base)
  end
  lines[#lines + 1] = "======="
  vim.list_extend(lines, h.theirs)
  lines[#lines + 1] = ">>>>>>> incoming side"
  return lines
end

--- @param ctx table Home context
--- @param row { name: string } a row of the Conflicts section
function M.open(ctx, row)
  local ui = require "opentui.ui"
  local path = row.name
  local state = { undo = {} }
  local function load()
    state.hunks, state.sig = conflict.hunks(ctx.dir, path)
  end
  local loaded, err = pcall(load)
  if not loaded then
    return ui.notice(tostring(err), { level = "error", wait = true })
  end
  -- git's sides swap during a rebase: "ours" is the branch being rebased onto.
  local rebasing = (require("git-gud.git.util").progress(ctx.dir) or {}).kind == "rebase"
  local handle
  local function render()
    handle:update {
      title = ("Resolve · %s · %d left"):format(vim.fn.strtrans(path), #state.hunks),
      sections = { hunks = { rows = rows(state.hunks) } },
    }
    ctx.refresh()
  end
  local function fail(e)
    vim.schedule(function()
      ui.notice(tostring(e), { level = "error", wait = true })
    end)
  end
  local function pick(side, event)
    local index = event.row and event.row.data and event.row.data.index
    if not index then
      return
    end
    local success, old, sig = pcall(conflict.pick, ctx.dir, path, index, side, state.sig)
    if not success then
      return fail(old)
    end
    state.undo[#state.undo + 1] = { text = old, sig = sig }
    load()
    render()
    if #state.hunks == 0 then
      ui.toast("All conflicts resolved: mark the file resolved with s", { level = "ok" })
    end
  end
  handle = ui.list {
    parent = true,
    id = "git-gud.conflict:" .. path,
    title = ("Resolve · %s · %d left"):format(vim.fn.strtrans(path), #state.hunks),
    columns = 1,
    esc = ui.features.esc and "close" or nil,
    start = ui.features.start and state.hunks[1] and "hunk-1" or nil,
    keys = {
      { key = "o", desc = rebasing and "keep onto side" or "keep ours", action = "ours", priority = 1 },
      { key = "t", desc = rebasing and "keep your commit" or "keep theirs", action = "theirs", priority = 1 },
      { key = "b", desc = "keep both", action = "both", priority = 2 },
      { key = "u", desc = "undo", action = "undo", priority = 2 },
      { key = "s", desc = "mark resolved", action = "stage", priority = 2 },
      { key = "e", desc = "edit file", action = "edit", priority = 3 },
    },
    sections = { { id = "hunks", title = "Conflicts", rows = rows(state.hunks) } },
    preview = {
      position = "right",
      on_preview = function(r, cb)
        local h = r.data and state.hunks[r.data.index]
        if h then
          cb(preview(h))
        else
          cb(nil, "Nothing selected")
        end
      end,
    },
    on_action = function(action, event)
      if action == "ours" or action == "theirs" or action == "both" then
        pick(action, event)
      elseif action == "undo" then
        local last = table.remove(state.undo)
        if not last then
          return ui.toast("Nothing to undo", { level = "info" })
        end
        local success, e = pcall(conflict.restore, ctx.dir, path, last.text, last.sig)
        if not success then
          state.undo[#state.undo + 1] = last
          return fail(e)
        end
        load()
        render()
      elseif action == "stage" then
        handle:close "select"
        ctx.apply("stage", { group = "conflicts", name = path }, nil, "mark resolved")
      elseif action == "edit" then
        handle:close "select"
        ctx.leave(function()
          vim.api.nvim_cmd({ cmd = "edit", args = { ctx.dir .. "/" .. path }, magic = { file = false } }, {})
        end)
      end
    end,
  }
  return handle
end

return M
