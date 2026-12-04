--- Diff app transport. Replace the term.open call with ui.app when the core
--- has an app session; the standalone run entry takes the same request.
local M = {}
local entry = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h") .. "/opentui/diff.tsx"
local current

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
  local ok, float, handle = pcall(function()
    return require("opentui.term").open {
      args = require("opentui").argv("run", { _ = { entry }, ["--"] = rest }),
      title = "Git diff",
      env = { GIT_GUD_THEME = require("opentui.theme").dump() },
      on_exit = function(code, tail)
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
