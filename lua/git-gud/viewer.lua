--- The one place that routes git-gud actions to a viewer. Every diff goes
--- through here, and each one is remembered so :GitGudWeb can open the same
--- comparison on the host's web page.
local deps = require "git-gud.deps"
local ui = require "git-gud.ui"

local M = {}

local TITLE = " git diff "

--- @class GitGudShown
--- @field cwd string
--- @field kind "range"|"commit"
--- @field from string|nil start of a range (a commit, a branch or HEAD)
--- @field to string|nil end of a range, nil when the working tree is the end
--- @field rev string|nil the commit (full id when it resolved), for kind "commit"

--- @type GitGudShown|nil
local last

--- @return GitGudShown|nil
function M.last()
  return last and vim.deepcopy(last) or nil
end

--- Forget the last diff. Tests use this; users never need to.
function M.reset()
  last = nil
end

--- Split what git diff takes into the two ends it compares. `a..b` and `a...b`
--- give both ends. A single revision is compared with the working tree, so `to`
--- is nil.
--- @param target string
--- @return string from, string|nil to
function M.parse_target(target)
  local from, _, to = target:match "^(.-)(%.%.%.?)(.-)$"
  if from and from ~= "" and to ~= "" then
    return from, to
  end
  return target, nil
end

--- Run `fn(lazydiff)`; a missing plugin or an error inside lazydiff becomes a popup.
--- @return boolean ok
local function with_viewer(fn)
  local ld, missing
  local diff = require "git-gud.diff"
  if diff.available() then
    ld = diff
  else
    ld, missing = deps.lazydiff()
  end
  if not ld then
    ui.error_popup(missing, TITLE)
    return false
  end
  local ok, err = pcall(fn, ld)
  if not ok then
    ui.error_popup("Diff viewer failed.\n\n" .. tostring(err), TITLE)
  end
  return ok
end

--- Everything uncommitted (staged and unstaged) against HEAD, toggling the modal.
--- @param cwd string
function M.toggle_worktree(cwd)
  with_viewer(function(ld)
    ld.toggle { mode = "diff", target = "HEAD", cwd = cwd }
    if ld.is_open() then
      last = { cwd = cwd, kind = "range", from = "HEAD" }
    end
  end)
end

--- Everything uncommitted against HEAD, always opening (never closing).
--- @param cwd string
function M.worktree(cwd)
  with_viewer(function(ld)
    -- lazydiff reports a failed open (and says why) by returning false.
    if ld.diff("HEAD", nil, cwd) ~= false then
      last = { cwd = cwd, kind = "range", from = "HEAD" }
    end
  end)
end

--- `git diff <target>`: a commit (against the working tree), `a..b` or `a...b`.
--- @param cwd string
--- @param target string
function M.range(cwd, target)
  with_viewer(function(ld)
    if ld.diff(target, nil, cwd) == false then
      return
    end
    local from, to = M.parse_target(target)
    last = { cwd = cwd, kind = "range", from = from, to = to }
  end)
end

--- One commit against its parent.
--- @param cwd string
--- @param rev string
function M.commit(cwd, rev)
  with_viewer(function(ld)
    if ld.show(rev, cwd) == false then
      return
    end
    -- Resolve now: "HEAD" means a different commit once the user commits again.
    local sha = require("git-gud.git").line(cwd, "rev-parse", "--verify", "--quiet", rev .. "^{commit}")
    last = { cwd = cwd, kind = "commit", rev = sha ~= "" and sha or rev }
  end)
end

return M
