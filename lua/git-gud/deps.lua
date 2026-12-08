--- The plugins git-gud.nvim cannot work without. lazydiff.nvim shows every
--- diff and popup.nvim draws every float, so a missing one is an error at
--- setup() time with the fix in the message, not a nil index later.
local M = {}

local REQUIRED = {
  { module = "lazydiff", repo = "hosua/lazydiff.nvim", why = "shows every diff" },
  { module = "popup", repo = "hosua/popup.nvim", why = "draws the menus and popups" },
  { module = "plenary.job", repo = "nvim-lua/plenary.nvim", why = "runs `git fetch origin` without blocking" },
}

--- @return { module: string, repo: string, why: string, err: string }[] missing
function M.missing()
  local out = {}
  for _, dep in ipairs(REQUIRED) do
    local ok, err = pcall(require, dep.module)
    if not ok and not (dep.module == "lazydiff" and require("git-gud.diff").available()) then
      out[#out + 1] = vim.tbl_extend("force", dep, { err = tostring(err):match "[^\n]*" })
    end
  end
  return out
end

--- Raise when a required plugin cannot be loaded.
function M.assert()
  local missing = M.missing()
  if #missing == 0 then
    return
  end
  local lines = { "git-gud.nvim needs plugins that are not installed:" }
  for _, dep in ipairs(missing) do
    lines[#lines + 1] = ("  %s (require %q failed): %s"):format(dep.repo, dep.module, dep.why)
  end
  lines[#lines + 1] = 'Add them to the lazy.nvim spec `dependencies`, for example { "hosua/lazydiff.nvim" }.'
  error(table.concat(lines, "\n"), 0)
end

--- The lazydiff module, or nil and a one-line reason.
--- @return table|nil lazydiff, string|nil err
function M.lazydiff()
  local ok, mod = pcall(require, "lazydiff")
  if ok then
    return mod
  end
  return nil, 'lazydiff.nvim is not installed (require "lazydiff" failed). Add hosua/lazydiff.nvim as a dependency.'
end

return M
