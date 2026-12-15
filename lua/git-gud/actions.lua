--- Action registry: every git-gud feature registers here under a stable action
--- id and lists the lazygit parity ids it implements (see git-gud.parity).
--- The parity data stays "pending"; the live status comes from this registry.
local M = {}

--- @class GitGudAction
--- @field id string
--- @field fn fun(...)
--- @field meta { parity?: string[], desc?: string, note?: string }

--- @type table<string, GitGudAction>
local actions = {}
local order = {}
local builtins_loaded = false

--- @param id string stable action id
--- @param fn fun(...)
--- @param meta { parity?: string[], desc?: string, note?: string }|nil
function M.register(id, fn, meta)
  assert(type(id) == "string" and id ~= "", "actions.register: id must be a non-empty string")
  assert(type(fn) == "function", "actions.register: fn must be a function")
  assert(not actions[id], ("actions.register: %q is already registered"):format(id))
  actions[id] = { id = id, fn = fn, meta = meta or {} }
  table.insert(order, id)
end

--- Remove an action (custom commands are re-registered when the config changes).
--- @param id string
function M.unregister(id)
  if actions[id] then
    actions[id] = nil
    for i, v in ipairs(order) do
      if v == id then
        table.remove(order, i)
        break
      end
    end
  end
end

local function ensure()
  if not builtins_loaded then
    builtins_loaded = true
    require("git-gud.builtin_actions").register()
  end
end

--- @param id string
--- @return GitGudAction|nil
function M.get(id)
  ensure()
  return actions[id]
end

--- Whether an action belongs on a Home tab: `meta.tab` is a tab id, "all" or a list of ids.
--- @param meta table
--- @param tab string
function M.on_tab(meta, tab)
  local t = meta.tab
  return t == tab or t == "all" or (type(t) == "table" and vim.tbl_contains(t, tab))
end

--- @return GitGudAction[] in registration order
function M.list()
  ensure()
  local out = {}
  for _, id in ipairs(order) do
    out[#out + 1] = actions[id]
  end
  return out
end

--- parity id -> the action ids that implement it.
--- @return table<string, string[]>
function M.parity_map()
  local map = {}
  for _, a in ipairs(M.list()) do
    for _, pid in ipairs(a.meta.parity or {}) do
      map[pid] = map[pid] or {}
      table.insert(map[pid], a.id)
    end
  end
  return map
end

--- Live status of a parity id: "implemented" when an action claims it.
--- @param parity_id string
--- @return "implemented"|"pending"
function M.status(parity_id)
  return M.parity_map()[parity_id] and "implemented" or "pending"
end

--- @return { implemented: integer, pending: integer, total: integer }
function M.summary()
  local map = M.parity_map()
  local impl = 0
  local entries = require "git-gud.parity"
  for _, e in ipairs(entries) do
    if map[e.id] then
      impl = impl + 1
    end
  end
  return { implemented = impl, pending = #entries - impl, total = #entries }
end

return M
