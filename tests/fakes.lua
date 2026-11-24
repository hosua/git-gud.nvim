--- Stand-ins for the windows, so integration specs can drive the logic that
--- sits behind them: record what a popup would have shown and call its handlers.
local M = {}

--- Replace popup.list_menu.open and git-gud's ui popups with recorders.
--- @return { menus: table[], errors: string[], infos: string[], toasts: table[], restore: fun() }
function M.windows()
  local list_menu = require "popup.list_menu"
  local ui = require "git-gud.ui"
  local saved = {
    open = list_menu.open,
    error_popup = ui.error_popup,
    info_popup = ui.info_popup,
    toast = ui.toast,
    toast_after_open = ui.toast_after_open,
    notice = ui.notice,
  }
  local rec = { menus = {}, errors = {}, infos = {}, toasts = {}, notices = {} }
  list_menu.open = function(spec)
    rec.menus[#rec.menus + 1] = spec
    return { win = 0, buf = 0, close = function() end }
  end
  ui.error_popup = function(msg)
    rec.errors[#rec.errors + 1] = msg
  end
  ui.info_popup = function(msg)
    rec.infos[#rec.infos + 1] = msg
  end
  ui.toast = function(lines, opts)
    rec.toasts[#rec.toasts + 1] = { lines = lines, opts = opts }
  end
  ui.toast_after_open = ui.toast
  ui.notice = function(lines, opts)
    rec.notices[#rec.notices + 1] = { lines = lines, opts = opts }
    if opts and opts.on_close then
      opts.on_close()
    end
  end
  function rec.restore()
    list_menu.open = saved.open
    for k, v in pairs(saved) do
      if k ~= "open" then
        ui[k] = v
      end
    end
  end
  return rec
end

--- All items of a recorded list menu, flattened.
--- @return table[]
function M.items(menu)
  local out = {}
  for _, g in ipairs(menu.groups) do
    vim.list_extend(out, g.items)
  end
  return out
end

--- The first item whose label contains `needle`.
function M.find(menu, needle)
  for _, item in ipairs(M.items(menu)) do
    if item.label:find(needle, 1, true) then
      return item
    end
  end
end

--- A recorded menu key handler by its lhs.
function M.key(menu, lhs)
  for _, k in ipairs(menu.keys or {}) do
    if k.key == lhs then
      return k.fn
    end
  end
end

return M
