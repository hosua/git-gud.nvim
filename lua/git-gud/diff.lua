--- Diff app transport. Replace the term.open call with ui.app when the core
--- has an app session; the standalone run entry takes the same request.
local M = {}
local entry = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h") .. "/opentui/diff.tsx"
local current

--- The app writes one JSON line per title change to $GIT_GUD_TITLE_FILE:
--- {"title": "Confirm discard", "danger": true}. Neovim draws this window's border, so
--- the app cannot colour it; the plugin follows the file instead.
--- @param line string|nil
--- @return { title: string, danger: boolean }|nil
function M.parse_title(line)
  if type(line) ~= "string" or vim.trim(line) == "" then
    return nil
  end
  local ok, data = pcall(vim.json.decode, line)
  if not ok or type(data) ~= "table" or type(data.title) ~= "string" then
    return nil
  end
  return { title = data.title, danger = data.danger == true }
end

--- `winhl` with the float title in the danger colour (or the normal title colour).
--- @param winhl string
--- @param danger boolean
function M.title_winhl(winhl, danger)
  local want = "FloatTitle:" .. (danger and "OpenTUITitleDanger" or "OpenTUITitle")
  local out, found = {}, false
  for entry in vim.gsplit(winhl or "", ",", { plain = true, trimempty = true }) do
    if vim.startswith(entry, "FloatTitle:") then
      out[#out + 1], found = want, true
    else
      out[#out + 1] = entry
    end
  end
  if not found then
    out[#out + 1] = want
  end
  return table.concat(out, ",")
end

--- Poll `path` and call `on_title(parsed)` whenever its last valid line changes.
--- @return fun() stop
local function watch_title(path, on_title)
  local timer = assert(vim.uv.new_timer())
  local last
  local function stop()
    if not timer:is_closing() then
      timer:stop()
      timer:close()
    end
  end
  timer:start(
    0,
    60,
    vim.schedule_wrap(function()
      local fh = io.open(path, "r")
      if not fh then
        return
      end
      local text = fh:read "*a"
      fh:close()
      local lines = vim.split(text, "\n", { plain = true })
      for i = #lines, 1, -1 do
        local parsed = M.parse_title(lines[i])
        if parsed then
          local key = parsed.title .. (parsed.danger and "!" or "")
          if key ~= last then
            last = key
            on_title(parsed)
          end
          return
        end
      end
    end)
  )
  return stop
end

function M.available()
  if require("git-gud.config").get().viewer == "lazydiff" then
    return false
  end
  local ok, host = pcall(require, "opentui")
  return ok and vim.fn.executable(host.bin()) == 1
end

function M.is_open()
  return current ~= nil and vim.api.nvim_win_is_valid(current.float.win)
end

function M.close()
  if current then
    local closing = current
    closing.closed = true
    current = nil
    if closing.stop_title then
      closing.stop_title()
    end
    closing.stop()
    closing.close_float()
  end
end

local function on_close()
  vim.cmd "checktime"
  local ok, gs = pcall(require, "gitsigns")
  if ok then
    pcall(gs.refresh)
  end
  for _, event in ipairs { "GitGudDiffClosed", "LazydiffClosed" } do
    vim.api.nvim_exec_autocmds("User", { pattern = event })
  end
end

--- @param opts table|nil {mode,target,paths,cwd,stdin} as in lazydiff.open
--- @return boolean opened
function M.open(opts)
  opts = opts or {}
  if opts.target and vim.startswith(opts.target, "-") then
    local msg = "Diff target must not start with '-'"
    vim.notify(msg, vim.log.levels.ERROR)
    return false, msg
  end
  if not M.available() then
    return require("lazydiff").open(opts)
  end
  local mode, cwd = opts.mode or "diff", opts.cwd or vim.fn.getcwd()
  local key = vim.json.encode { mode, cwd, opts.target or "", opts.paths or {}, opts.stdin or "" }
  if M.is_open() and current.key == key then
    vim.api.nvim_set_current_win(current.float.win)
    vim.cmd "startinsert"
    return true
  end
  local rest = { "--mode=" .. mode, "--cwd=" .. cwd }
  local target, tmp = opts.target
  if mode == "patch" and opts.stdin then
    tmp = vim.fn.tempname()
    vim.fn.writefile(vim.split(opts.stdin, "\n", { plain = true }), tmp, "b")
    target = tmp
  end
  if target then
    rest[#rest + 1] = "--target=" .. target
  end
  if opts.paths and #opts.paths > 0 then
    rest[#rest + 1] = "--"
    vim.list_extend(rest, opts.paths)
  end
  M.close()
  local ctl
  local title_file = vim.fn.tempname()
  local stop_title = function() end
  local ok, float, handle = pcall(function()
    return require("opentui.term").open {
      args = require("opentui").argv("run", { _ = { entry }, ["--"] = rest }),
      title = "Git diff",
      env = { GIT_GUD_THEME = require("opentui.theme").dump(), GIT_GUD_TITLE_FILE = title_file },
      on_exit = function(code, tail)
        stop_title()
        vim.fn.delete(title_file)
        if tmp then
          vim.fn.delete(tmp)
        end
        if current == ctl then
          current = nil
        end
        if code ~= 0 and not (ctl and ctl.closed) then
          vim.notify("Git diff: " .. table.concat(tail or {}, "\n"), vim.log.levels.ERROR)
        end
        on_close()
      end,
    }
  end)
  if not ok or not float then
    if tmp then
      vim.fn.delete(tmp)
    end
    if not ok then
      vim.notify(tostring(float), vim.log.levels.ERROR)
    end
    return false
  end
  ctl = handle
  -- A confirm (discard, unstage) retitles the window and turns the title red.
  stop_title = watch_title(title_file, function(t)
    if ctl.closed or not vim.api.nvim_win_is_valid(ctl.float.win) then
      return
    end
    ctl.set_title(t.title)
    vim.wo[ctl.float.win].winhighlight = M.title_winhl(vim.wo[ctl.float.win].winhighlight, t.danger)
  end)
  ctl.stop_title = stop_title
  ctl.key = key
  current = ctl
  return true
end

function M.toggle(opts)
  if M.is_open() then
    M.close()
    return false
  end
  return M.open(opts)
end

function M.diff(target, paths, cwd)
  return M.open { mode = "diff", target = target, paths = paths, cwd = cwd }
end

function M.show(target, cwd)
  return M.open { mode = "show", target = target, cwd = cwd }
end

return M
