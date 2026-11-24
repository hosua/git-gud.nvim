--- What the repo looks like right now, from cheap local git calls. Nothing here
--- fetches, so "behind" means behind your last fetch. No UI.
local config = require "git-gud.config"
local git = require "git-gud.git"

local M = {}

--- @class GitGudCommit
--- @field hash string
--- @field title string
--- @field age string relative, e.g. "2 days ago"
--- @field index integer 1 is newest

--- @class GitGudState
--- @field cwd string
--- @field root string repo top level
--- @field dirty boolean tracked files differ from HEAD (staged or not)
--- @field untracked boolean new files git does not track yet
--- @field branch string "HEAD" when detached
--- @field detached boolean
--- @field base string|nil origin/main or origin/master, if present
--- @field ahead boolean HEAD adds commits on top of base
--- @field merge_base string|nil short id of where HEAD left base
--- @field behind integer commits on base that HEAD lacks
--- @field conflicts MergeConflict[]|nil merging base into HEAD; nil when not behind or unknown
--- @field conflict_key string|nil HEAD and base ids, for "already seen this"
--- @field commits GitGudCommit[]

--- merge-tree results by "HEAD-id base-id". The answer cannot change while both
--- ids stay put, and the diff key gets pressed far more often than either moves.
--- @type table<string, MergeConflict[]>
local conflict_cache = {}

--- Conflict popups already dismissed with Enter, by the same key. Seen once per
--- HEAD/base pair; after that a red note says it instead.
--- @type table<string, boolean>
local conflicts_seen = {}

--- @param cwd string
--- @param n integer
--- @return GitGudCommit[]
function M.recent_commits(cwd, n)
  local res = git.run(cwd, "log", "--format=%h%x09%s%x09%cr", "-n", tostring(n))
  if res.code ~= 0 then
    return {}
  end
  local out = {}
  for i, line in ipairs(vim.split(res.stdout, "\n", { trimempty = true })) do
    local hash, title, age = line:match "^(%S+)\t(.-)\t(.-)$"
    if hash then
      out[#out + 1] = { hash = hash, title = title, age = age, index = i }
    end
  end
  return out
end

--- @param cwd string
--- @param base string|nil
--- @return integer behind, MergeConflict[]|nil conflicts, string|nil key
local function trunk_status(cwd, base)
  if not base then
    return 0, nil, nil
  end
  local behind = git.behind_count(cwd, base)
  if behind == 0 then
    return 0, nil, nil
  end
  local ids = vim.split(git.line(cwd, "rev-parse", "HEAD", base), "\n")
  local key = #ids == 2 and (ids[1] .. " " .. ids[2]) or nil
  if key and conflict_cache[key] then
    return behind, conflict_cache[key], key
  end
  local conflicts = git.merge_conflicts(cwd, base)
  if key and conflicts then
    conflict_cache[key] = conflicts
  end
  return behind, conflicts, key
end

--- Forget the conflict caches. Tests use this.
function M.reset()
  conflict_cache, conflicts_seen = {}, {}
end

--- @param cwd string
--- @return GitGudState
function M.repo_state(cwd)
  -- dirty counts tracked files only: an untracked file has no diff against
  -- HEAD, so a worktree diff would open on nothing. The merge-base view lists
  -- untracked files in the note, so it checks both.
  local dirty, untracked = false, false
  for _, line in ipairs(vim.split(git.run(cwd, "status", "--porcelain").stdout, "\n", { trimempty = true })) do
    if line:sub(1, 2) == "??" then
      untracked = true
    else
      dirty = true
    end
  end
  local branch = git.line(cwd, "rev-parse", "--abbrev-ref", "HEAD")
  local root = git.line(cwd, "rev-parse", "--show-toplevel")
  local trunk = git.resolve_base(cwd)
  local behind, conflicts, conflict_key = trunk_status(cwd, trunk)
  local merge_base = trunk and git.line(cwd, "merge-base", trunk, "HEAD") or ""
  if merge_base ~= "" then
    merge_base = git.line(cwd, "rev-parse", "--short", merge_base)
  end
  return {
    cwd = cwd,
    root = root ~= "" and root or cwd,
    dirty = dirty,
    untracked = untracked,
    branch = branch,
    detached = branch == "HEAD",
    base = trunk,
    ahead = trunk ~= nil and git.range_has_changes(cwd, trunk .. "...HEAD"),
    merge_base = merge_base ~= "" and merge_base or nil,
    behind = behind,
    conflicts = conflicts,
    conflict_key = conflict_key,
    commits = M.recent_commits(cwd, config.get().log_count),
  }
end

--- Branches HEAD can be compared with: the trunk first, then remote and local
--- branches by most recent commit. The current branch and origin/HEAD (an alias
--- of the trunk) are left out.
--- @param state GitGudState
--- @return string[]
function M.branch_refs(state)
  local res =
    git.run(state.cwd, "for-each-ref", "--sort=-committerdate", "--format=%(refname)", "refs/remotes", "refs/heads")
  local refs = state.base and { state.base } or {}
  for _, full in ipairs(vim.split(res.stdout, "\n", { trimempty = true })) do
    local short = full:gsub("^refs/heads/", ""):gsub("^refs/remotes/", "")
    if not full:match "^refs/remotes/[^/]+/HEAD$" and short ~= state.branch and short ~= state.base then
      refs[#refs + 1] = short
    end
  end
  return refs
end

--- Is there work that is not in a commit yet (tracked or untracked)?
--- @param state GitGudState
--- @return boolean
function M.has_uncommitted(state)
  return state.dirty or state.untracked
end

--- Does the diff key need to stop and show the conflict popup first?
--- @param state GitGudState
--- @return boolean
function M.needs_check(state)
  return state.conflicts ~= nil and #state.conflicts > 0 and not conflicts_seen[state.conflict_key or ""]
end

--- Remember that the conflict popup for this HEAD/base pair was dismissed.
--- @param state GitGudState
function M.mark_seen(state)
  if state.conflict_key then
    conflicts_seen[state.conflict_key] = true
  end
end

--- What the plain diff key does. Only a dirty tree is clear enough to skip the menu.
--- @param state GitGudState
--- @param force_menu boolean|nil
--- @return "worktree"|"menu"|"nothing"
function M.choose(state, force_menu)
  if not force_menu and state.dirty then
    return "worktree"
  end
  if not state.dirty and #state.commits == 0 then
    return "nothing"
  end
  return "menu"
end

--- The merge base of `ref` and HEAD as a short id, or nil.
--- @param cwd string
--- @param ref string
--- @return string|nil
function M.merge_base(cwd, ref)
  local mb = git.line(cwd, "merge-base", ref, "HEAD")
  if mb == "" then
    return nil
  end
  local short = git.line(cwd, "rev-parse", "--short", mb)
  return short ~= "" and short or mb
end

return M
