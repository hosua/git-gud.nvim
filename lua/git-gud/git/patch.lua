--- Custom patches: pick files, hunks or single lines of one commit, then apply
--- the result to the working tree, undo it, or move it between commits.
---
--- History is never edited by an interactive rebase. The commits are rebuilt
--- in the object database (temporary index, `merge-tree`, `commit-tree`) and
--- only then does `reset --hard` move the branch, so a patch that does not fit
--- refuses before anything on disk has changed. Every call is argv-only.
local git = require "git-gud.git"
local rebase = require "git-gud.git.rebase"
local u = require "git-gud.git.util"
local need = u.need
local M = {}

---------------------------------------------------------------------------
-- Raw git with exact bytes (the line-oriented helpers would eat a final "\n")

local function sys(dir, env, stdin, ...)
  local e = { GIT_TERMINAL_PROMPT = "0", GIT_EDITOR = "true", LC_ALL = "C" }
  for k, v in pairs(env or {}) do
    e[k] = v
  end
  local res = vim.system({ "git", ... }, { cwd = dir, env = e, stdin = stdin, text = false, timeout = 60000 }):wait()
  return { code = res.code, stdout = res.stdout or "", stderr = res.stderr or "" }
end

local function must(dir, env, stdin, ...)
  local res = sys(dir, env, stdin, ...)
  if res.code ~= 0 then
    error(u.failure(res), 0)
  end
  return res.stdout
end

local function trim(s)
  return (s:gsub("%s+$", ""))
end

---------------------------------------------------------------------------
-- Diff parsing

--- @class GitGudPatchLine
--- @field k string " ", "+", "-" or "\\"
--- @field t string text without the marker

--- @class GitGudPatchHunk
--- @field header string
--- @field old_start integer
--- @field old_count integer
--- @field new_start integer
--- @field new_count integer
--- @field tail string text after the closing @@
--- @field lines GitGudPatchLine[]

--- @class GitGudPatchFile
--- @field path string
--- @field header string[] lines before the first hunk
--- @field hunks GitGudPatchHunk[]
--- @field text string the file's diff, verbatim
--- @field status string A, M, D or T
--- @field whole_only boolean binary, mode change or other change that cannot be split

--- Parse one file's `diff-tree -p` text.
--- @return GitGudPatchFile
function M.parse(path, text)
  local lines = vim.split(text, "\n", { plain = true })
  if lines[#lines] == "" then
    lines[#lines] = nil
  end
  local f = { path = path, header = {}, hunks = {}, text = text, status = "M", whole_only = false }
  local hunk
  for _, line in ipairs(lines) do
    local os_, oc, ns, nc, tail = line:match "^@@ %-(%d+),?(%d*) %+(%d+),?(%d*) @@(.*)$"
    if os_ and not (hunk and false) then
      hunk = {
        header = line,
        old_start = tonumber(os_),
        old_count = oc == "" and 1 or tonumber(oc),
        new_start = tonumber(ns),
        new_count = nc == "" and 1 or tonumber(nc),
        tail = tail,
        lines = {},
      }
      f.hunks[#f.hunks + 1] = hunk
    elseif hunk then
      local k = line:sub(1, 1)
      if k == " " or k == "+" or k == "-" or k == "\\" then
        hunk.lines[#hunk.lines + 1] = { k = k, t = line:sub(2) }
      end
    else
      f.header[#f.header + 1] = line
      if line:match "^new file mode" then
        f.status = "A"
      elseif line:match "^deleted file mode" then
        f.status = "D"
      elseif line:match "^old mode" or line:match "^new mode" or line:match "^GIT binary patch" then
        f.whole_only = true
      elseif line:match "^Binary files" or line:match "^similarity index" or line:match "^rename " then
        f.whole_only = true
      end
    end
  end
  if #f.hunks == 0 then
    f.whole_only = true
  end
  return f
end

local function commit_oid(dir, oid)
  need(type(oid) == "string" and oid:match "^%x+$", "Select a commit first")
  local full = trim(sys(dir, nil, nil, "rev-parse", "--verify", "--end-of-options", oid .. "^{commit}").stdout)
  need(full == oid, "Unknown commit")
  return full
end

local function parents(dir, oid)
  local line = trim(must(dir, nil, nil, "rev-list", "--parents", "-n", "1", oid))
  local list = vim.split(line, " ", { plain = true })
  table.remove(list, 1)
  return list
end

--- Files a commit changes, in path order.
--- @return { path: string, status: string }[]
function M.files(dir, oid)
  commit_oid(dir, oid)
  need(#parents(dir, oid) <= 1, "Merge commits cannot be used to build a patch")
  local out =
    must(dir, nil, nil, "diff-tree", "-r", "-z", "--root", "--no-commit-id", "--no-renames", "--name-status", oid)
  local fields, list = vim.split(out, "\0", { plain = true, trimempty = true }), {}
  for i = 1, #fields - 1, 2 do
    list[#list + 1] = { status = fields[i]:sub(1, 1), path = fields[i + 1] }
  end
  table.sort(list, function(a, b)
    return a.path < b.path
  end)
  return list
end

--- One file of a commit, parsed.
--- @return GitGudPatchFile
function M.file(dir, oid, path)
  commit_oid(dir, oid)
  need(type(path) == "string" and path ~= "", "Select a file first")
  local text = must(
    dir,
    nil,
    nil,
    "--literal-pathspecs",
    "-c",
    "core.quotepath=false",
    "diff-tree",
    "-p",
    "--root",
    "--no-commit-id",
    "--no-ext-diff",
    "--no-color",
    "--no-renames",
    "--binary",
    "--full-index",
    "-r",
    oid,
    "--",
    path
  )
  need(text ~= "", "That file is not part of this commit")
  return M.parse(path, text)
end

---------------------------------------------------------------------------
-- The selection (per repository, in memory like lazygit's)

local selection = {}

local function key(dir)
  return u.gitdir(dir)
end

--- @return { oid: string, files: table<string, { whole?: boolean, lines?: table<string, boolean> }> }|nil
function M.get(dir)
  local s = selection[key(dir)]
  if s and next(s.files) == nil then
    return nil
  end
  return s
end

function M.reset(dir)
  selection[key(dir)] = nil
end

local function current(dir, oid)
  local k = key(dir)
  local s = selection[k]
  if s and next(s.files) == nil then
    s = nil
  end
  need(
    not s or s.oid == oid,
    ("A patch from %s is being built: reset it first (Patch menu, Reset patch)"):format(s and s.oid:sub(1, 7) or "")
  )
  if not s then
    s = { oid = oid, files = {} }
    selection[k] = s
  end
  return s
end

local function change_keys(file)
  local keys = {}
  for hi, h in ipairs(file.hunks) do
    for li, l in ipairs(h.lines) do
      if l.k == "+" or l.k == "-" then
        keys[#keys + 1] = hi .. ":" .. li
      end
    end
  end
  return keys
end

--- Whether every change line of a file is in the patch.
function M.file_state(dir, oid, path)
  local s = selection[key(dir)]
  local entry = s and s.oid == oid and s.files[path]
  if not entry then
    return "none"
  end
  if entry.whole then
    return "all"
  end
  local n = 0
  for _ in pairs(entry.lines or {}) do
    n = n + 1
  end
  if n == 0 then
    return "none"
  end
  local total = #change_keys(M.file(dir, oid, path))
  return n >= total and "all" or "some"
end

--- Include or exclude a whole file.
function M.toggle_file(dir, oid, path)
  oid = commit_oid(dir, oid)
  M.file(dir, oid, path)
  local s = current(dir, oid)
  if M.file_state(dir, oid, path) == "all" then
    s.files[path] = nil
    return false
  end
  s.files[path] = { whole = true }
  return true
end

--- Include every file under a directory, or none when all are already in.
function M.toggle_dir(dir, oid, prefix)
  oid = commit_oid(dir, oid)
  need(type(prefix) == "string" and prefix ~= "", "Select a directory")
  local list = require("git-gud.tree").under(M.files(dir, oid), prefix)
  need(#list > 0, "That directory has no changed files in this commit")
  local s = current(dir, oid)
  local all = true
  for _, f in ipairs(list) do
    if M.file_state(dir, oid, f.path) ~= "all" then
      all = false
    end
  end
  for _, f in ipairs(list) do
    s.files[f.path] = (not all) and { whole = true } or nil
  end
  return not all
end

--- Include every file, or none when all are already in.
function M.toggle_all(dir, oid)
  oid = commit_oid(dir, oid)
  local list = M.files(dir, oid)
  need(#list > 0, "This commit changes no files")
  local s = current(dir, oid)
  local all = true
  for _, f in ipairs(list) do
    if M.file_state(dir, oid, f.path) ~= "all" then
      all = false
    end
  end
  for _, f in ipairs(list) do
    s.files[f.path] = (not all) and { whole = true } or nil
  end
  return not all
end

--- Include or exclude change lines of one file: `picks` is a list of
--- { hunk, line }. A picked line that is context is refused.
function M.toggle_lines(dir, oid, path, picks)
  oid = commit_oid(dir, oid)
  local file = M.file(dir, oid, path)
  need(not file.whole_only, "This file can only be added as a whole (binary or mode change)")
  local s = current(dir, oid)
  local entry = s.files[path] or { lines = {} }
  if entry.whole then
    entry = { lines = {} }
    for _, k in ipairs(change_keys(file)) do
      entry.lines[k] = true
    end
  end
  entry.lines = entry.lines or {}
  local all_in = true
  for _, p in ipairs(picks) do
    local hunk = file.hunks[p[1]]
    local line = hunk and hunk.lines[p[2]]
    need(line and (line.k == "+" or line.k == "-"), "Only added or removed lines can be picked")
    if not entry.lines[p[1] .. ":" .. p[2]] then
      all_in = false
    end
  end
  for _, p in ipairs(picks) do
    entry.lines[p[1] .. ":" .. p[2]] = (not all_in) or nil
  end
  s.files[path] = next(entry.lines) and entry or nil
  return not all_in
end

--- @return { oid: string, files: integer, lines: integer }|nil
function M.summary(dir)
  local s = M.get(dir)
  if not s then
    return nil
  end
  local files, lines = 0, 0
  for path, entry in pairs(s.files) do
    files = files + 1
    local f = M.file(dir, s.oid, path)
    lines = lines + (entry.whole and #change_keys(f) or vim.tbl_count(entry.lines or {}))
  end
  return { oid = s.oid, files = files, lines = lines }
end

---------------------------------------------------------------------------
-- Building the patch text

--- Header lines of a file whose created or deleted state does not hold for the partial patch.
local function fix_header(file, shape, old_total, new_total)
  local out = {}
  local becomes_existing = file.status == "A" and shape == "post" and old_total > 0
  local keeps_file = file.status == "D" and shape == "pre" and new_total > 0
  for _, line in ipairs(vim.list_slice(file.header, 2)) do
    if keeps_file and line:match "^deleted file mode" then
      line = nil
    elseif becomes_existing and line:match "^new file mode" then
      line = nil
    elseif keeps_file and line:match "^%+%+%+ /dev/null" then
      line = "+++ b/" .. file.path
    elseif becomes_existing and line:match "^%-%-%- /dev/null" then
      line = "--- a/" .. file.path
    end
    out[#out + 1] = line
  end
  return out
end

--- The picked lines of one file as a unified diff, in one of two shapes:
---   "pre":  for a tree that has none of the commit's changes in the hunks it touches
---           (unpicked + dropped, unpicked - kept as context);
---   "post": for a tree that has every change except it is being asked to add or
---           remove the picked ones (unpicked + kept as context, unpicked - dropped).
local function select_hunks(file, entry, shape)
  local picked, delta = {}, 0
  local old_total, new_total = 0, 0
  for hi, h in ipairs(file.hunks) do
    local body, oc, nc, any = {}, 0, 0, false
    local last_kept
    local picked_add, picked_del = 0, 0
    for li, l in ipairs(h.lines) do
      local want = entry.lines[hi .. ":" .. li]
      if l.k == " " then
        body[#body + 1], oc, nc, last_kept = " " .. l.t, oc + 1, nc + 1, true
      elseif l.k == "+" then
        if want then
          body[#body + 1], nc, any, last_kept = "+" .. l.t, nc + 1, true, true
          picked_add = picked_add + 1
        elseif shape == "post" then
          body[#body + 1], oc, nc, last_kept = " " .. l.t, oc + 1, nc + 1, true
        else
          last_kept = false
        end
      elseif l.k == "-" then
        if want then
          body[#body + 1], oc, any, last_kept = "-" .. l.t, oc + 1, true, true
          picked_del = picked_del + 1
        elseif shape == "post" then
          last_kept = false
        else
          body[#body + 1], oc, nc, last_kept = " " .. l.t, oc + 1, nc + 1, true
        end
      elseif last_kept then
        body[#body + 1] = "\\" .. l.t
      end
    end
    if any then
      local os_, ns
      if shape == "post" then
        -- The new side is the commit's own: its line numbers are the original ones.
        ns = h.new_start
        os_ = ns - delta
        if oc == 0 and nc > 0 then
          os_ = os_ - 1
        elseif nc == 0 and oc > 0 then
          os_ = os_ + 1
        end
      else
        os_ = h.old_start
        if oc == 0 then
          ns = h.old_start == 0 and 1 or h.old_start + delta + 1
        elseif nc == 0 then
          ns = h.old_start + delta - 1
        else
          ns = h.old_start + delta
        end
      end
      picked[#picked + 1] = ("@@ -%d,%d +%d,%d @@%s"):format(os_, oc, ns, nc, h.tail)
      vim.list_extend(picked, body)
      delta = delta + (nc - oc)
      old_total, new_total = old_total + oc, new_total + nc
    end
  end
  if #picked == 0 then
    return nil
  end
  local out = { file.header[1] }
  vim.list_extend(out, fix_header(file, shape, old_total, new_total))
  vim.list_extend(out, picked)
  return table.concat(out, "\n") .. "\n"
end

--- The unified diff of the selection. nil when nothing is selected.
--- @return string|nil
--- @param shape "pre"|"post"|nil see select_hunks; "pre" by default
function M.build(dir, shape)
  shape = shape or "pre"
  local s = M.get(dir)
  if not s then
    return nil
  end
  commit_oid(dir, s.oid)
  local paths = vim.tbl_keys(s.files)
  table.sort(paths)
  local out = {}
  for _, path in ipairs(paths) do
    local entry = s.files[path]
    local file = M.file(dir, s.oid, path)
    if entry.whole then
      out[#out + 1] = file.text
    else
      local text = select_hunks(file, entry, shape)
      if text then
        out[#out + 1] = text
      end
    end
  end
  if #out == 0 then
    return nil
  end
  return table.concat(out)
end

--- sha256 of the patch the user was shown, for the staleness check.
function M.signature(dir)
  local text = M.build(dir)
  return text and vim.fn.sha256(text) or nil
end

local function patch_for(dir, sig)
  local s = need(M.get(dir), "No patch is being built: pick files, hunks or lines in a commit first")
  local text = need(M.build(dir), "The patch is empty")
  if sig then
    need(sig == vim.fn.sha256(text), "The patch changed after you confirmed; open the Patch menu again")
  end
  return text, s
end

---------------------------------------------------------------------------
-- Applying

local function apply_args(mode, reverse)
  local args = { "apply", "--whitespace=nowarn" }
  if mode == "index" then
    args[#args + 1] = "--index"
  elseif mode == "cached" then
    args[#args + 1] = "--cached"
  end
  if reverse then
    args[#args + 1] = "-R"
  end
  return args
end

--- Apply the patch to the working tree. git applies all or nothing.
--- @param opts { reverse?: boolean, sig?: string }
function M.apply(dir, opts)
  opts = opts or {}
  local text = patch_for(dir, opts.sig)
  need(not u.progress(dir), "Finish the operation in progress first")
  -- Undoing: the tree has the commit's other changes. Doing: it has none of them.
  if opts.reverse then
    text = M.build(dir, "post")
  end
  local args = apply_args("worktree", opts.reverse)
  local res = sys(dir, nil, text, unpack(args))
  need(res.code == 0, "The patch does not apply to the working tree:\n" .. u.failure(res))
  return { files = vim.tbl_count(M.get(dir).files) }
end

--- The patch text, for the clipboard.
function M.text(dir)
  local text = patch_for(dir)
  return text
end

---------------------------------------------------------------------------
-- Rewriting history

local EMPTY_TREE = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"

local function tree_of(dir, commit)
  if not commit then
    return EMPTY_TREE
  end
  return trim(must(dir, nil, nil, "rev-parse", "--verify", commit .. "^{tree}"))
end

--- A tree equal to `tree` with the patch applied (or unapplied) to it, built in
--- a throwaway index so nothing in the repository's own state moves.
local function patched_tree(dir, tree, text, reverse)
  local idx = u.gitdir(dir) .. "/git-gud-patch-index"
  vim.fn.delete(idx)
  local env = { GIT_INDEX_FILE = idx }
  local success, result = pcall(function()
    must(dir, env, nil, "read-tree", tree)
    local res = sys(dir, env, text, "apply", "--cached", "--whitespace=nowarn", reverse and "-R" or nil)
    if res.code ~= 0 then
      error(u.failure(res), 0)
    end
    return trim(must(dir, env, nil, "write-tree"))
  end)
  vim.fn.delete(idx)
  if not success then
    error(result, 0)
  end
  return result
end

--- author and message of a commit, so a rebuilt commit keeps them
local function meta(dir, oid)
  local raw = must(dir, nil, nil, "cat-file", "commit", oid)
  local head, msg = raw:match "^(.-)\n\n(.*)$"
  head = head or raw
  local name, email, date = head:match "\nauthor ([^\n]-) <([^\n]*)> (%d+ [+-]%d+)"
  if not name then
    name, email, date = head:match "^author ([^\n]-) <([^\n]*)> (%d+ [+-]%d+)"
  end
  need(name, "Cannot read the author of " .. oid:sub(1, 7))
  return { name = name, email = email, date = date, msg = msg or "" }
end

local function commit_tree(dir, tree, parent, m)
  local env
  if m.name then
    env = { GIT_AUTHOR_NAME = m.name, GIT_AUTHOR_EMAIL = m.email, GIT_AUTHOR_DATE = m.date }
  end
  local args = { "commit-tree", tree }
  if parent then
    vim.list_extend(args, { "-p", parent })
  end
  vim.list_extend(args, { "-F", "-" })
  return trim(must(dir, env, m.msg, unpack(args)))
end

local function subject(dir, oid)
  return trim(must(dir, nil, nil, "log", "-1", "--format=%s", oid))
end

--- Replay `items` (oldest first) on top of `tip`. An item is { pick = oid }
--- (cherry-picked by a three-way tree merge) or { tree, msg, meta? } (a commit
--- with exactly that tree). Returns the new tip.
local function replay(dir, tip, items)
  for _, item in ipairs(items) do
    if item.pick then
      local p = parents(dir, item.pick)[1]
      if tip == p then
        tip = item.pick
      else
        local res = sys(
          dir,
          nil,
          nil,
          "merge-tree",
          "--write-tree",
          "--no-messages",
          "--merge-base=" .. (p or EMPTY_TREE),
          tip or EMPTY_TREE,
          item.pick
        )
        if res.code ~= 0 then
          error(
            ("The patch does not fit with %s %s: nothing was changed"):format(
              item.pick:sub(1, 7),
              subject(dir, item.pick)
            ),
            0
          )
        end
        tip = commit_tree(dir, trim((res.stdout:match "^[^\n]+")), tip, meta(dir, item.pick))
      end
    else
      tip = commit_tree(dir, item.tree, tip, item.meta or { msg = item.msg })
    end
  end
  return tip
end

local function idle_clean(dir)
  need(git.has_commits(dir), "No commits yet")
  local p = u.progress(dir)
  need(not (p and p.kind == "bisect"), "A bisect is running: reset it before rewriting history")
  need(not p, ("A %s is in progress: continue or abort it first"):format(p and p.kind or ""))
  need(not u.dirty(dir), "Commit or stash local changes first")
  need(
    must(dir, nil, nil, "ls-files", "--others", "--ignored", "--exclude-standard") == "",
    "Move ignored files aside first"
  )
end

--- @param opts { sig?: string, op: string, message?: string, target?: string }
--- op: remove, index, new_commit, new_commit_before, existing
function M.rewrite(dir, opts)
  idle_clean(dir)
  local text, s = patch_for(dir, opts.sig)
  -- The same picks for a tree that already has the commit's other changes.
  local post = M.build(dir, "post")
  local c = commit_oid(dir, s.oid)
  need(
    sys(dir, nil, nil, "merge-base", "--is-ancestor", c, "HEAD").code == 0,
    "The patch is from a commit that is not on this branch: reset it"
  )
  local head = trim(must(dir, nil, nil, "rev-parse", "HEAD"))
  local op = opts.op
  local target
  if op == "existing" or op == "new_commit_before" then
    target = commit_oid(dir, opts.target)
    need(
      sys(dir, nil, nil, "merge-base", "--is-ancestor", target, c).code == 0,
      "Choose the patch's own commit or an older one on this branch"
    )
  end
  if op == "new_commit" or op == "new_commit_before" then
    need(type(opts.message) == "string" and vim.trim(opts.message) ~= "", "Write a commit message first")
  end
  local start = target or c
  local base = parents(dir, start)[1]
  local chain = rebase.range(dir, base)
  local new_tip
  local success, err = pcall(function()
    local c_parent = parents(dir, c)[1]
    -- The patch's commit with the patch taken out of it.
    local c_minus = commit_tree(dir, patched_tree(dir, tree_of(dir, c), post, true), c_parent, meta(dir, c))
    -- chain runs from `start` to HEAD; the patch's own commit is swapped for c_minus
    local items = {}
    for _, e in ipairs(chain) do
      items[#items + 1] = { pick = e.oid == c and c_minus or e.oid }
    end
    local tip = base
    local message = opts.message and (vim.trim(opts.message) .. "\n")
    if op == "remove" or op == "index" then
      tip = c_parent
    elseif op == "new_commit" then
      -- the new commit sits right above the patch's commit
      tip = c_parent
      table.insert(items, 2, { tree = false, shape = "post", msg = message })
    elseif op == "new_commit_before" then
      table.insert(items, 1, { tree = false, shape = "pre", msg = message })
    else -- existing: the target absorbs the patch
      need(target ~= c, "Choose an older commit than the patch's own")
      items[1] = { tree = patched_tree(dir, tree_of(dir, target), text, false), meta = meta(dir, target) }
    end
    -- A new commit's tree is whatever the tip is at that point plus the patch.
    local out = tip
    for _, item in ipairs(items) do
      if item.tree == false then
        item.tree = patched_tree(dir, tree_of(dir, out), item.shape == "post" and post or text, false)
      end
      out = replay(dir, out, { item })
    end
    new_tip = out
  end)
  need(success, tostring(err))
  need(new_tip and new_tip ~= head, "That would not change anything")
  local res = sys(dir, nil, nil, "reset", "--hard", new_tip)
  need(res.code == 0, u.failure(res))
  if op == "index" then
    local applied = sys(dir, nil, post, unpack(apply_args("index", false)))
    if applied.code ~= 0 then
      sys(dir, nil, nil, "reset", "--hard", head)
      error("The patch does not apply on top of the rewritten branch; nothing was changed:\n" .. u.failure(applied), 0)
    end
  end
  M.reset(dir)
  return { head = new_tip, old = head }
end

return M
