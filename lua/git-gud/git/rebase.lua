--- Interactive rebase, cherry-pick and the in-progress controls (continue, skip,
--- abort). Rebases never open an editor: the todo is written by this module
--- through GIT_SEQUENCE_EDITOR and reworded messages through GIT_EDITOR, so a
--- conflict leaves git's own in-progress state for `git rebase --continue`.
local git = require "git-gud.git"
local u = require "git-gud.git.util"
local need = u.need
local M = {}

M.ACTIONS = { pick = true, reword = true, edit = true, squash = true, fixup = true, drop = true }

local function scratch(dir)
  return u.gitdir(dir) .. "/git-gud/rebase"
end

local function write(path, text)
  local f = assert(io.open(path, "wb"))
  f:write(text)
  f:close()
end

--- Environment for a rebase started or resumed here: the todo and reword
--- queue live inside the git dir so `continue` after a conflict still finds them.
local function env(dir)
  local d = scratch(dir)
  if not vim.uv.fs_stat(d .. "/editor.sh") then
    return {}
  end
  return {
    GIT_EDITOR = 'sh "$GG_EDITOR"',
    GIT_SEQUENCE_EDITOR = 'sh "$GG_SEQ"',
    GG_EDITOR = d .. "/editor.sh",
    GG_SEQ = d .. "/seq.sh",
    GG_TODO = d .. "/todo",
    GG_QUEUE = d,
  }
end

--- Git strips lines that start with the comment character from an edited
--- message. A byte no message starts with keeps `#123 closes it` intact, and
--- still lets git strip its own "# This is a combination of..." squash lines
--- (it writes them with the same character). Every call that may open a
--- message editor must use it, including continue.
local COMMENT = "core.commentChar=\1"

local function cleanup(dir)
  if not u.progress(dir) then
    vim.fn.delete(scratch(dir), "rf")
  end
end

--- Result of a command that may stop half way (rebase, cherry-pick, merge).
--- Errors only when nothing was started.
local function outcome(dir, res)
  local p = u.progress(dir)
  if res.code == 0 then
    if p then
      return { stopped = "edit", message = "Stopped: amend the commit, then continue", out = res.stdout }
    end
    cleanup(dir)
    return { out = res.stdout }
  end
  if p then
    return { stopped = #u.unmerged(dir) > 0 and "conflict" or "paused", message = u.failure(res), out = res.stdout }
  end
  cleanup(dir)
  error(u.failure(res), 0)
end

local function idle(dir)
  local p = u.progress(dir)
  need(not p, ("A %s is in progress: continue or abort it first"):format(p and p.kind or ""))
end

local function parent(dir, oid)
  local parents = git.line(dir, "rev-list", "--parents", "-n", "1", oid)
  local list = vim.split(parents, " ", { plain = true })
  need(#list <= 2, "Merge commits cannot be changed with a rebase")
  return list[2]
end

--- Commits of base..HEAD, oldest first. base = nil starts at the root commit.
function M.range(dir, base)
  local args = { "log", "--reverse", "--no-show-signature", "--format=%H%x09%P%x09%s" }
  args[#args + 1] = base and (base .. "..HEAD") or "HEAD"
  local res = git.run(dir, unpack(args))
  need(res.code == 0, u.failure(res))
  local out = {}
  for line in res.stdout:gmatch "[^\n]+" do
    local oid, parents, subject = line:match "^(%x+)\t([^\t]*)\t(.*)$"
    need(oid and not parents:find(" ", 1, true), "The range holds a merge commit; a rebase would flatten it")
    out[#out + 1] = { oid = oid, short = oid:sub(1, 7), subject = subject, action = "pick" }
  end
  return out
end

--- The plan a user edits: everything from just below `oid` up to HEAD, as picks.
function M.plan(dir, oid)
  need(git.has_commits(dir), "No commits yet")
  need(
    git.run(dir, "merge-base", "--is-ancestor", oid, "HEAD").code == 0,
    "That commit is not part of the current branch"
  )
  local base = parent(dir, oid)
  return { base = base, entries = M.range(dir, base) }
end

local SEQ = 'cat "$GG_TODO" > "$1"\n'
local EDITOR = [[
d=$GG_QUEUE
n=$(cat "$d/next" 2>/dev/null || echo 1)
[ -f "$d/$n.old" ] || exit 0
first=$(head -n 1 "$1")
[ "$first" = "$(cat "$d/$n.old")" ] || exit 0
cat "$d/$n.new" > "$1"
echo $((n + 1)) > "$d/next"
]]

--- Start a rebase onto `base` (nil = root) with the given entries, oldest
--- first. `entries` must be exactly the commits that are there now.
function M.start(dir, base, entries)
  need(git.has_commits(dir), "No commits yet")
  idle(dir)
  need(not u.dirty(dir), "Commit or stash local changes first")
  if base then
    need(git.run(dir, "rev-parse", "--verify", "--end-of-options", base .. "^{commit}").code == 0, "Unknown base")
  end
  local current = M.range(dir, base)
  need(#current == #entries and #entries > 0, "The history changed since this plan was made; open it again")
  local want = {}
  for _, c in ipairs(current) do
    want[c.oid] = (want[c.oid] or 0) + 1
  end
  local lines, first, rewords = {}, nil, {}
  for _, e in ipairs(entries) do
    need(want[e.oid], "The history changed since this plan was made; open it again")
    want[e.oid] = nil
    need(M.ACTIONS[e.action], "Unknown rebase action: " .. tostring(e.action))
    if e.action ~= "drop" and not first then
      first = e.action
      need(first ~= "squash" and first ~= "fixup", "The first kept commit cannot be squashed or fixed up")
    end
    local subject = git.line(dir, "log", "-1", "--format=%s", e.oid)
    lines[#lines + 1] = ("%s %s %s"):format(e.action, e.oid, subject)
    if e.action == "reword" then
      need(type(e.message) == "string" and vim.trim(e.message) ~= "", "Write the new commit message first")
      local old = vim.split(git.run(dir, "log", "-1", "--format=%B", e.oid).stdout, "\n", { plain = true })[1]
      rewords[#rewords + 1] = { old = old, new = vim.trim(e.message) .. "\n" }
    end
  end
  local d = scratch(dir)
  vim.fn.delete(d, "rf")
  vim.fn.mkdir(d, "p")
  write(d .. "/todo", table.concat(lines, "\n") .. "\n")
  write(d .. "/seq.sh", SEQ)
  write(d .. "/editor.sh", EDITOR)
  write(d .. "/next", "1\n")
  for i, r in ipairs(rewords) do
    write(("%s/%d.old"):format(d, i), r.old .. "\n")
    write(("%s/%d.new"):format(d, i), r.new)
  end
  local args = {
    "-c",
    COMMENT,
    "-c",
    "rebase.autoSquash=false",
    "-c",
    "rebase.updateRefs=false",
    "rebase",
    "-i",
    "--no-autostash",
  }
  args[#args + 1] = base or "--root"
  return outcome(dir, u.sys(dir, env(dir), unpack(args)))
end

--- One-step edits of a single commit, expressed as a rebase.
--- kind: reword, squash, fixup, drop, edit, move_up, move_down
function M.simple(dir, kind, oid, opts)
  need(git.has_commits(dir), "No commits yet")
  need(
    git.run(dir, "merge-base", "--is-ancestor", oid, "HEAD").code == 0,
    "That commit is not part of the current branch"
  )
  local below = parent(dir, oid)
  local base = below
  if kind == "squash" or kind == "fixup" or kind == "move_down" then
    need(below, kind == "move_down" and "This is the oldest commit" or "There is no commit below to combine with")
    base = parent(dir, below)
  end
  local entries = M.range(dir, base)
  local at
  for i, e in ipairs(entries) do
    if e.oid == oid then
      at = i
    end
  end
  need(at, "That commit is not part of the current branch")
  local e = entries[at]
  if kind == "move_up" then
    need(entries[at + 1], "This is already the newest commit")
    entries[at], entries[at + 1] = entries[at + 1], entries[at]
  elseif kind == "move_down" then
    entries[at], entries[at - 1] = entries[at - 1], entries[at]
  elseif kind == "reword" then
    local subject = opts and opts.message
    need(type(subject) == "string" and vim.trim(subject) ~= "", "Write the new commit message first")
    local old = git.run(dir, "log", "-1", "--format=%B", oid).stdout
    local rest = old:match "^[^\n]*\n(.*)$" or ""
    e.action, e.message = "reword", vim.trim(subject) .. "\n" .. rest
  else
    need(M.ACTIONS[kind], "Unknown rebase action: " .. kind)
    e.action = kind
  end
  return M.start(dir, base, entries)
end

--- `git commit --fixup` for a commit, from what is staged.
function M.fixup_commit(dir, oid)
  idle(dir)
  need(git.run(dir, "diff", "--cached", "--quiet").code == 1, "Stage the changes for the fixup first")
  need(git.run(dir, "merge-base", "--is-ancestor", oid, "HEAD").code == 0, "That commit is not part of this branch")
  return u.runenv(dir, nil, "commit", "--fixup=" .. oid)
end

--- continue, skip or abort whatever is in progress.
function M.control(dir, op)
  local p = need(u.progress(dir), "Nothing is in progress")
  need(p.kind ~= "bisect", "A bisect is running: use the bisect menu (b) to mark or reset it")
  need(op == "continue" or op == "skip" or op == "abort", "Unknown operation")
  if op == "skip" then
    need(p.kind ~= "merge", "A merge cannot be skipped: resolve it or abort")
  elseif op == "continue" then
    local left = u.unmerged(dir)
    need(#left == 0, ("Resolve the remaining conflicts first (%d file%s)"):format(#left, #left == 1 and "" or "s"))
  end
  local res
  if vim.uv.fs_stat(scratch(dir) .. "/editor.sh") then
    res = u.sys(dir, env(dir), "-c", COMMENT, p.kind, "--" .. op)
  else
    res = u.sys(dir, env(dir), p.kind, "--" .. op)
  end
  if op == "abort" then
    need(res.code == 0, u.failure(res))
    cleanup(dir)
    return { out = res.stdout }
  end
  return outcome(dir, res)
end

-- Copy and paste of commits. The selection is per repository and lives in
-- memory, like lazygit's.
local copied = {}

local function key(dir)
  return u.gitdir(dir)
end

function M.copied(dir)
  return copied[key(dir)] or {}
end

function M.toggle_copy(dir, oid)
  local k = key(dir)
  local list = copied[k] or {}
  for i, o in ipairs(list) do
    if o == oid then
      table.remove(list, i)
      copied[k] = list
      return false
    end
  end
  need(git.run(dir, "rev-parse", "--verify", "--end-of-options", oid .. "^{commit}").code == 0, "Unknown commit")
  list[#list + 1] = oid
  copied[k] = list
  return true
end

function M.reset_copied(dir)
  copied[key(dir)] = nil
end

function M.paste(dir)
  idle(dir)
  need(git.has_commits(dir), "No commits yet")
  local list = vim.deepcopy(M.copied(dir))
  need(#list > 0, "Nothing is copied: press C on a commit first")
  need(not u.dirty(dir), "Commit or stash local changes first")
  local depth = {}
  for _, oid in ipairs(list) do
    local parents = git.line(dir, "rev-list", "--parents", "-n", "1", oid)
    need(parents ~= "", "A copied commit no longer exists")
    need(not parents:find " .* ", "Merge commits cannot be copied")
    depth[oid] = tonumber(git.line(dir, "rev-list", "--count", oid)) or 0
  end
  -- Oldest first, so dependent commits apply in order; unrelated ones keep
  -- the order they were copied in.
  local order = {}
  for i, oid in ipairs(list) do
    order[oid] = i
  end
  table.sort(list, function(a, b)
    if depth[a] ~= depth[b] then
      return depth[a] < depth[b]
    end
    return order[a] < order[b]
  end)
  local res = u.sys(dir, nil, "cherry-pick", unpack(list))
  local result = outcome(dir, res)
  if not result.stopped then
    M.reset_copied(dir)
  end
  return result
end

return M
