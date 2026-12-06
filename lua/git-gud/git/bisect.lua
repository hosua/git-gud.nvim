--- git bisect: start, mark good, bad or skip, reset. Bisecting moves HEAD and the
--- files, so every call that can do that refuses a dirty tree, and only an
--- object id that was just checked is ever passed on.
local git = require "git-gud.git"
local u = require "git-gud.git.util"
local need = u.need
local M = {}

local function commit(dir, oid)
  need(type(oid) == "string" and oid:match "^%x+$", "Select a commit first")
  local full = vim.trim(u.sys(dir, nil, "rev-parse", "--verify", "--end-of-options", oid .. "^{commit}").stdout)
  need(full == oid, "Unknown commit")
  return full
end

--- @return { bad: string|nil, good: string[], skip: string[], head: string }|nil
function M.state(dir)
  local gd = u.gitdir(dir)
  if gd == "" or not vim.uv.fs_stat(gd .. "/BISECT_START") then
    return nil
  end
  local s = { good = {}, skip = {}, head = git.line(dir, "rev-parse", "HEAD") }
  local res = u.sys(dir, nil, "for-each-ref", "--format=%(refname) %(objectname)", "refs/bisect")
  for line in res.stdout:gmatch "[^\n]+" do
    local ref, oid = line:match "^refs/bisect/(%S+) (%x+)$"
    if ref == "bad" then
      s.bad = oid
    elseif ref and ref:match "^good%-" then
      s.good[#s.good + 1] = oid
    elseif ref and ref:match "^skip%-" then
      s.skip[#s.skip + 1] = oid
    end
  end
  return s
end

--- mark of an object id: "bad", "good", "skip" or nil
function M.mark_of(state, oid)
  if not state then
    return nil
  end
  if state.bad == oid then
    return "bad"
  end
  for _, kind in ipairs { "good", "skip" } do
    for _, o in ipairs(state[kind]) do
      if o == oid then
        return kind
      end
    end
  end
end

--- Tracked changes only: bisecting back past a commit that added a folder leaves
--- that folder behind as untracked, and git itself refuses if a checkout would overwrite one.
local function changed(dir)
  local res = u.sys(dir, nil, "status", "--porcelain=v1", "-z", "--no-renames", "-uno")
  return res.code ~= 0 or res.stdout ~= ""
end

local function ready(dir)
  need(git.has_commits(dir), "No commits yet")
  local p = u.progress(dir)
  if p and p.kind == "bisect" then
    p = nil
  end
  need(not p, ("A %s is in progress: continue or abort it first"):format(p and p.kind or ""))
  need(not changed(dir), "Commit or stash local changes first: bisecting checks out other commits")
end

--- @return { out: string, found: boolean }
local function run(dir, ...)
  local res = u.sys(dir, nil, ...)
  need(res.code == 0, u.failure(res))
  local out = vim.trim(res.stdout)
  return { out = out, found = out:find("is the first", 1, true) ~= nil }
end

--- Begin a bisect. Nothing moves until one good and one bad commit are marked.
function M.start(dir)
  ready(dir)
  need(not M.state(dir), "A bisect is already running: mark commits or reset it")
  return run(dir, "bisect", "start")
end

--- @param kind "good"|"bad"|"skip"
function M.mark(dir, kind, oid)
  need(kind == "good" or kind == "bad" or kind == "skip", "Unknown bisect mark")
  need(M.state(dir), "No bisect is running: start one first")
  ready(dir)
  return run(dir, "bisect", kind, commit(dir, oid))
end

--- Stop and return to where the bisect began.
function M.reset(dir)
  need(M.state(dir), "No bisect is running")
  need(not changed(dir), "Commit or stash local changes first")
  return run(dir, "bisect", "reset")
end

--- Rows for Home's Repo tab: what has been marked so far.
function M.log(dir)
  local s = M.state(dir)
  if not s then
    return {}
  end
  local out = {}
  if s.bad then
    out[#out + 1] = { kind = "bad", oid = s.bad }
  end
  for _, o in ipairs(s.good) do
    out[#out + 1] = { kind = "good", oid = o }
  end
  for _, o in ipairs(s.skip) do
    out[#out + 1] = { kind = "skip", oid = o }
  end
  return out
end

return M
