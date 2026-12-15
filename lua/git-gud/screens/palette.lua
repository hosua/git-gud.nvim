--- Both menus are projections of the registry; keep the original repo/row
--- context rather than deriving either from a terminal buffer.
local actions = require "git-gud.actions"
local M = {}

-- The Home context the pickers belong to. Weak: Home's own closures keep it alive while the window is
-- open (and a picker opened over it keeps it through its handlers); a module-level strong reference
-- kept the last Home's rows, handle and closures in Neovim after the window was gone.
local current = setmetatable({}, { __mode = "v" })

--- @param ctx table|nil
function M.set_current(ctx)
  current.ctx = ctx
end

--- @return table|nil
function M.get_current()
  return current.ctx
end

function M.pick(title, rows, select)
  local ui = require "opentui.ui"
  if #rows == 0 then
    return ui.notice("No matching rows", { level = "info" })
  end
  local chosen
  local ctx = current.ctx
  local h
  h = ui.list {
    parent = true,
    id = "git-gud.pick-action",
    title = title,
    columns = 1,
    search = (ui.features.search_filter and "filter") or ui.features.search or nil,
    esc = ui.features.esc and "close" or nil,
    start = ui.features.start and rows[1].id or nil,
    sections = { { id = "choices", title = "Choices", rows = rows } },
    on_select = function(row, ctx)
      if row then
        chosen = row
        ctx.handle:close "select"
      end
    end,
    on_close = function()
      if ctx and ctx.pop then
        ctx.pop(h)
        -- A cancelled picker hands the keyboard to the window it was opened over.
        if not chosen then
          ctx.refocus()
        end
      end
      if chosen then
        vim.schedule(function()
          select(chosen)
        end)
      end
    end,
  }
  if ctx and ctx.push then
    ctx.push(h)
  end
  return h
end

function M.open(ctx, only_row)
  local rows = {}
  for _, action in ipairs(actions.list()) do
    local m = action.meta
    if
      not only_row
      or (actions.on_tab(m, ctx.tab) and (not m.groups or (ctx.row and vim.tbl_contains(m.groups, ctx.row.group))))
    then
      rows[#rows + 1] =
        { id = action.id, label = m.desc or action.id, hint = action.id, hl = m.confirm and "danger" or nil }
    end
  end
  return M.pick(only_row and "Row actions" or "Git command palette", rows, function(selected)
    local action = actions.get(selected.id)
    if action.meta.tab then
      action.fn(ctx)
    else
      ctx.leave(function()
        action.fn()
      end)
    end
  end)
end

return M
