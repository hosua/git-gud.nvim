--- The interactive rebase plan: the commits that will be replayed, newest first
--- like the Log, each with the action it will get. Nothing runs until `<C-s>`
--- and a confirmation; the plan is checked against the history again then.
local git = require "git-gud.git"
local M = {}

local HL = { drop = "danger", squash = "warn", fixup = "warn", reword = "info", edit = "info" }
local LABEL = { edit = "stop" }

local function rows(entries)
  local out = {}
  for i = #entries, 1, -1 do
    local e = entries[i]
    out[#out + 1] = {
      id = e.oid,
      label = ("%-6s %s %s"):format(LABEL[e.action] or e.action, e.short, vim.fn.strtrans(e.subject)),
      hl = HL[e.action],
      data = { oid = e.oid },
    }
  end
  return out
end

local function index(entries, oid)
  for i, e in ipairs(entries) do
    if e.oid == oid then
      return i
    end
  end
end

--- @param ctx table Home context (dir, apply, ask)
--- @param plan { base: string|nil, entries: table[] }
function M.open(ctx, plan)
  local ui = require "opentui.ui"
  local entries, handle = plan.entries, nil
  if #entries == 0 then
    return ui.notice("Nothing to rebase", { level = "info" })
  end
  local function render(select)
    handle:update {
      title = ("Rebase plan · %d commits"):format(#entries),
      sections = { todo = { rows = rows(entries) } },
    }
    if select and handle.select then
      handle:select(select)
    end
  end
  local function set(i, action)
    if (action == "squash" or action == "fixup") and i == 1 then
      return ui.toast("Nothing below to combine with", { level = "warn" })
    end
    entries[i].action, entries[i].message = action, nil
    render(entries[i].oid)
  end
  local keys = {
    { key = "p", desc = "pick", action = "pick", priority = 2 },
    { key = "s", desc = "squash", action = "squash", priority = 2 },
    { key = "f", desc = "fixup", action = "fixup", priority = 2 },
    { key = "d", desc = "drop", action = "drop", priority = 1, danger = true, confirm = false },
    { key = "r", desc = "reword", action = "reword", priority = 2 },
    { key = "e", desc = "stop", action = "edit", priority = 3 },
    { key = "<C-k>", desc = "move up", action = "up", priority = 3 },
    { key = "<C-j>", desc = "move down", action = "down", priority = 3 },
    { key = "<C-s>", desc = "start", action = "start", priority = 1 },
  }
  handle = ui.list {
    parent = true,
    id = "git-gud.rebase-plan",
    title = ("Rebase plan · %d commits"):format(#entries),
    columns = 1,
    keys = keys,
    start = ui.features.start and entries[#entries].oid or nil,
    sections = { { id = "todo", title = "Todo (newest first)", rows = rows(entries) } },
    on_action = function(action, event)
      if action == "start" then
        local n = 0
        for _, e in ipairs(entries) do
          n = n + (e.action ~= "pick" and 1 or 0)
        end
        return ctx.ask("Start interactive rebase", ("%d commits, %d changed"):format(#entries, n), function()
          handle:close "select"
          ctx.apply("rebase_run", nil, { base = plan.base, entries = entries }, "interactive rebase")
        end)
      end
      local i = event.row and event.row.data and index(entries, event.row.data.oid)
      if not i then
        return
      end
      if action == "up" or action == "down" then
        local j = action == "up" and i + 1 or i - 1
        if entries[j] then
          entries[i], entries[j] = entries[j], entries[i]
          if entries[1].action == "squash" or entries[1].action == "fixup" then
            entries[1].action = "pick"
            ui.toast("The oldest commit cannot be combined: set to pick", { level = "warn" })
          end
          render(entries[j].oid)
        end
      elseif action == "reword" then
        local e = entries[i]
        ui.input {
          parent = true,
          title = "Reword",
          prompt = "Subject",
          default = e.subject,
          on_submit = function(text)
            if text and vim.trim(text) ~= "" then
              local old = git.run(ctx.dir, "log", "-1", "--format=%B", e.oid).stdout
              e.action, e.message = "reword", vim.trim(text) .. "\n" .. (old:match "^[^\n]*\n(.*)$" or "")
              render(e.oid)
            end
          end,
        }
      else
        set(i, action)
      end
    end,
  }
  return handle
end

return M
