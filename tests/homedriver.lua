--- A fake opentui host that drives screens.home exactly as the real tabs would.
local M = {}

-- Fake host driving screens.home exactly as the real tabs would.
function M.driver(d, features)
  local old = vim.fn.getcwd()
  local saved = package.loaded["opentui.ui"]
  local rec = { notices = {}, toasts = {}, lists = {}, patches = {}, focus_log = {}, handles = {}, opened = {} }
  local ui =
    { features = vim.tbl_extend("force", { tabs = true, search = true, esc = true, start = true }, features or {}) }
  local handle
  handle = {
    close = function()
      if rec.tabs and rec.tabs.on_close and not rec.closed then
        rec.closed = true
        rec.tabs.on_close()
      end
    end,
    is_open = function()
      return true
    end,
    focus = function(self)
      rec.focus_log[#rec.focus_log + 1] = self
    end,
    update = function(_, patch)
      rec.patches[#rec.patches + 1] = patch
      rec.patch = patch
    end,
  }
  function ui.tabs(spec)
    rec.tabs = spec
    return handle
  end
  --- Every list is its own window: it can be open or closed and takes focus.
  function ui.list(spec)
    rec.opened[#rec.opened + 1] = { kind = "list", spec = spec }
    rec.list = spec
    rec.lists[#rec.lists + 1] = spec
    local h = { open = true }
    function h.close(self)
      self.open = false
    end
    function h.is_open(self)
      return self.open
    end
    function h.focus(self)
      rec.focus_log[#rec.focus_log + 1] = self
    end
    function h.update(_, patch)
      rec.patches[#rec.patches + 1] = patch
      rec.patch = patch
    end
    rec.handles[spec] = h
    return h
  end
  function ui.confirm(spec)
    rec.opened[#rec.opened + 1] = { kind = "confirm", spec = spec }
    rec.dialog = spec
  end
  function ui.input(spec)
    rec.opened[#rec.opened + 1] = { kind = "input", spec = spec }
    rec.input = spec
  end
  function ui.form(spec)
    rec.opened[#rec.opened + 1] = { kind = "form", spec = spec }
    rec.form = spec
  end
  function ui.toast(msg)
    rec.toasts[#rec.toasts + 1] = msg
  end
  function ui.notice(msg, o)
    rec.notices[#rec.notices + 1] = { msg = msg, o = o }
  end
  package.loaded["opentui.ui"] = ui
  vim.cmd.cd(d)
  -- Home resolves the repository from the current buffer; start from an unnamed one.
  vim.cmd "silent! %bwipeout!"
  vim.cmd.enew()
  rec.handle = handle
  rec.home = require "git-gud.screens.home"
  rec.home.open()
  function rec.tab(id)
    for _, t in ipairs(rec.tabs.tabs) do
      if t.id == id then
        return t.spec
      end
    end
  end
  function rec.key(tab, id, data)
    rec.dialog, rec.list, rec.input, rec.form = nil, nil, nil, nil
    rec.tab(tab).on_action("home." .. id, { row = data and { data = data } or nil, handle = handle })
  end
  --- invoke via "menu" or "palette"; returns false when the action is not offered
  function rec.via(how, tab, id, data)
    rec.dialog, rec.list, rec.input, rec.form = nil, nil, nil, nil
    local event = { row = data and { data = data } or nil, handle = handle }
    rec.tab(tab).on_action(how, event)
    local picked
    for _, r in ipairs(rec.list.sections[1].rows) do
      if r.id == "home." .. id then
        picked = r
      end
    end
    if not picked then
      return false
    end
    rec.list.on_select(picked, { handle = { close = function() end } })
    rec.list.on_close()
    vim.wait(300, function()
      return rec.dialog ~= nil or rec.input ~= nil or rec.form ~= nil
    end)
    return true
  end
  function rec.close()
    vim.cmd "silent! %bwipeout!"
    vim.cmd.cd(old)
    package.loaded["opentui.ui"] = saved
  end
  return rec
end

function M.with_driver(d, fn, features)
  local rec = M.driver(d, features)
  local success, err = pcall(fn, rec)
  rec.close()
  assert(success, err)
end

return M
