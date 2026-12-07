--- Repository snapshots and mutations for Home. All paths are relative to the
--- repository root; row data never comes from parsing the displayed label.
local git = require "git-gud.git"
local reflog = require "git-gud.git.reflog"
local remote = require "git-gud.git.remote"
local rebase = require "git-gud.git.rebase"
local conflict = require "git-gud.git.conflict"
local bisect = require "git-gud.git.bisect"
local worktree = require "git-gud.git.worktree"
local submodule = require "git-gud.git.submodule"
local M = {}

--- Which file groups Status shows, per repository ("all" when unset).
local status_modes = {
  all = { "staged", "unstaged", "untracked", "conflicts" },
  staged = { "staged" },
  unstaged = { "unstaged" },
  untracked = { "untracked" },
  tracked = { "staged", "unstaged", "conflicts" },
  conflicts = { "conflicts" },
}
local status_filters = {}
M.STATUS_MODES = { "all", "staged", "unstaged", "tracked", "untracked", "conflicts" }
function M.status_filter(dir)
  return status_filters[require("git-gud.git.util").gitdir(dir)] or "all"
end
function M.set_status_filter(dir, mode)
  require("git-gud.git.util").need(status_modes[mode], "Unknown file filter")
  status_filters[require("git-gud.git.util").gitdir(dir)] = mode ~= "all" and mode or nil
end

--- The commit-log filter of each repository (author and/or path), in memory.
local filters = {}
function M.filter(dir)
  return filters[require("git-gud.git.util").gitdir(dir)]
end
--- @param f { author?: string, path?: string }|nil nil or empty clears it
function M.set_filter(dir, f)
  local key = require("git-gud.git.util").gitdir(dir)
  local a, p = f and vim.trim(f.author or "") or "", f and vim.trim(f.path or "") or ""
  if a == "" and p == "" then
    filters[key] = nil
    return
  end
  -- Try it before keeping it: a path outside the repository would break every refresh.
  local args = { "--literal-pathspecs", "log", "-1", "--format=%H", "--fixed-strings" }
  if a ~= "" then
    args[#args + 1] = "--author=" .. a
  end
  vim.list_extend(args, { "--", p ~= "" and p or "." })
  local res = require("git-gud.git.util").sys(dir, nil, unpack(args))
  require("git-gud.git.util").need(res.code == 0, require("git-gud.git.util").failure(res))
  filters[key] = { author = a ~= "" and a or nil, path = p ~= "" and p or nil }
end

local u = require "git-gud.git.util"
local need, run = u.need, u.run

-- plenary.job is line-oriented. Only status needs the original bytes, since
-- spaces, newlines and pathspec magic are all legal in a filename.
local function status(dir)
  local res = vim
    .system({
      "git",
      "status",
      "--porcelain=v1",
      "-bz",
      "--no-renames",
      "-uall",
      "--ignore-submodules=none",
    }, { cwd = dir })
    :wait()
  if res.code ~= 0 then
    error(u.failure(res), 0)
  end
  local records = vim.split(res.stdout, "\0", { plain = true, trimempty = true })
  local header = table.remove(records, 1)
  return records, header:sub(4)
end

local function add(rows, group, name, hint, oid, ref, hl)
  -- The pinned host uses the row id as its preview heading. Keep common
  -- filenames readable, but never send raw control bytes to a terminal.
  local escaped = (ref or name):gsub("[^%w%./_ @{}%-]", function(c)
    return ("%%%02X"):format(c:byte())
  end)
  local id = group .. ": " .. escaped
  rows[group][#rows[group] + 1] = {
    id = id,
    label = vim.fn.strtrans(name),
    hint = vim.fn.strtrans(hint or ""),
    hl = hl,
    data = { group = group, name = name, oid = oid, ref = ref },
  }
end

local function files(dir, rows)
  local records, header = status(dir)
  for _, record in ipairs(records) do
    local xy, path = record:sub(1, 2), record:sub(4)
    if xy == "??" then
      add(rows, "untracked", path)
    elseif xy:find("U", 1, true) or xy == "AA" or xy == "DD" then
      add(rows, "conflicts", path, xy, nil, nil, "warn")
    else
      if xy:sub(1, 1) ~= " " then
        add(rows, "staged", path, xy, nil, nil, "ok")
      end
      if xy:sub(2) ~= " " then
        add(rows, "unstaged", path, xy)
      end
    end
  end
  return header
end

local function groups()
  return {
    staged = {},
    unstaged = {},
    untracked = {},
    conflicts = {},
    commits = {},
    local_refs = {},
    remote_refs = {},
    tags = {},
    stashes = {},
    reflog = {},
    remotes = {},
    worktrees = {},
    submodules = {},
    bisect = {},
    todo = {},
  }
end

function M.read(dir)
  local rows = groups()
  local header = files(dir, rows)
  local mode = M.status_filter(dir)
  if mode ~= "all" then
    for _, group in ipairs(status_modes.all) do
      if not vim.tbl_contains(status_modes[mode], group) then
        rows[group] = {}
      end
    end
    header = header .. " · showing " .. mode .. " files"
  end
  local progress = u.progress(dir)
  if progress and progress.kind == "bisect" then
    progress = nil -- shown as "bisecting" below
  end
  if progress then
    local steps = progress.step and progress.total and (" (%d/%d)"):format(progress.step, progress.total) or ""
    header = header .. " · " .. progress.kind .. " in progress" .. steps
    if progress.kind == "rebase" then
      M.read_todo(dir, progress, rows)
    end
  end
  local marks = bisect.state(dir)
  if git.has_commits(dir) then
    local args = {
      "--literal-pathspecs",
      "log",
      "--max-count=" .. require("git-gud.config").get().log_count,
      "--no-show-signature",
      "--format=%H%x09%h%x09%ar%x09%an%x09%d%x09%s",
    }
    local filter = M.filter(dir)
    -- Bisecting checks out older commits; keep the commit marked bad in view.
    if marks and marks.bad then
      vim.list_extend(args, { "HEAD", marks.bad })
    end
    if filter and filter.author then
      vim.list_extend(args, { "--fixed-strings", "--regexp-ignore-case", "--author=" .. filter.author })
    end
    if filter and filter.path then
      vim.list_extend(args, { "--", filter.path })
    end
    local log = run(dir, unpack(args))
    if filter then
      local what = {}
      what[#what + 1] = filter.author and "author" or nil
      what[#what + 1] = filter.path and "path" or nil
      header = header .. " · log filtered by " .. table.concat(what, " and ")
    end
    for line in log:gmatch "[^\n]+" do
      local oid, short, age, author, refs, subject = line:match "^(%x+)\t(%x+)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t(.*)$"
      add(rows, "commits", short .. " " .. subject, author .. " · " .. age .. refs, oid, oid)
    end
  end
  local fmt =
    "%(objectname)%09%(refname)%09%(HEAD)%09%(upstream:short)%09%(upstream:track)%09%(committerdate:relative)%09%(subject)"
  for line in run(dir, "for-each-ref", "--format=" .. fmt, "refs/heads", "refs/remotes", "refs/tags"):gmatch "[^\n]+" do
    local oid, ref, head, upstream, track, age, subject =
      line:match "^(%x+)\t([^\t]+)\t(.)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t(.*)$"
    local prefix, name = ref:match "^refs/([^/]+)/(.*)"
    local hint = (head == "*" and "current · " or "") .. upstream .. track .. " " .. age .. " " .. subject
    add(
      rows,
      ({ heads = "local_refs", remotes = "remote_refs", tags = "tags" })[prefix],
      name,
      hint,
      oid,
      ref,
      head == "*" and "ok" or nil
    )
  end
  for line in run(dir, "stash", "list", "--format=%gd%x09%H%x09%gs"):gmatch "[^\n]+" do
    local ref, oid, msg = line:match "^([^\t]+)\t(%x+)\t(.*)$"
    add(rows, "stashes", ref, msg, oid, ref)
  end
  if git.has_commits(dir) then
    for _, e in ipairs(reflog.entries(dir, 100)) do
      add(rows, "reflog", e.short .. " " .. e.msg, e.sel .. " · " .. e.age, e.oid, e.sel)
    end
  end
  for _, r in ipairs(remote.list(dir)) do
    add(rows, "remotes", r.name, r.url, nil, r.name)
  end
  for _, w in ipairs(worktree.list(dir)) do
    add(rows, "worktrees", w.path, nil, w.head, nil, w.current and "ok" or (w.prunable and "warn" or nil))
    local row = rows.worktrees[#rows.worktrees]
    -- The path is long and differs per machine: it is in the preview; the row names the branch.
    row.label = vim.fn.strtrans(w.branch or ("detached " .. w.head:sub(1, 7)))
    row.hint = (w.main and "main worktree" or "linked")
      .. (w.current and " · current" or "")
      .. (w.locked and " · locked" or "")
      .. (w.prunable and " · folder missing" or "")
  end
  for _, s in ipairs(submodule.list(dir)) do
    add(rows, "submodules", s.path, s.state .. " · " .. s.url, s.oid, nil, s.state ~= "ok" and "warn" or nil)
  end
  if marks then
    header = header .. " · bisecting"
    for _, group in ipairs { "commits", "reflog" } do
      for _, row in ipairs(rows[group]) do
        local kind = bisect.mark_of(marks, row.data.oid)
        if kind then
          row.hint = (kind == "skip" and "skipped" or kind) .. " · " .. row.hint
          row.hl = ({ bad = "danger", good = "ok", skip = "warn" })[kind]
        end
      end
    end
    for _, m in ipairs(bisect.log(dir)) do
      local subject = git.line(dir, "log", "-1", "--format=%s", m.oid)
      add(
        rows,
        "bisect",
        m.kind .. " " .. m.oid:sub(1, 7) .. " " .. subject,
        "marked " .. m.kind,
        m.oid,
        m.oid,
        ({ bad = "danger", good = "ok", skip = "warn" })[m.kind]
      )
    end
  end
  local copied = {}
  for _, oid in ipairs(rebase.copied(dir)) do
    copied[oid] = true
  end
  for _, group in ipairs { "commits", "reflog" } do
    for _, row in ipairs(rows[group]) do
      if copied[row.data.oid] then
        row.marked = true
        row.hint = "copied · " .. row.hint
      end
    end
  end
  return { header = header, rows = rows }
end

--- The commits reachable from one ref (a branch, remote branch or tag), as the
--- same "commits" rows the Log has, so every Log action accepts them. The ref is
--- resolved to a commit first and `--end-of-options` keeps a name like `-x` a ref.
--- @param dir string repository root
--- @param ref string full refname such as refs/heads/main
--- @return { rows: table[], tip: string }
function M.commits_of(dir, ref)
  need(type(ref) == "string" and ref ~= "", "Select a branch or tag first")
  local tip = git.line(dir, "rev-parse", "--verify", "--quiet", "--end-of-options", ref .. "^{commit}")
  need(tip ~= "", "That ref no longer exists; refresh Home")
  local rows = groups()
  local log = run(
    dir,
    "log",
    "--max-count=" .. require("git-gud.config").get().log_count,
    "--no-show-signature",
    "--format=%H%x09%h%x09%ar%x09%an%x09%d%x09%s",
    tip,
    "--"
  )
  for line in log:gmatch "[^\n]+" do
    local oid, short, age, author, refs, subject = line:match "^(%x+)\t(%x+)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t(.*)$"
    add(rows, "commits", short .. " " .. subject, author .. " · " .. age .. refs, oid, oid)
  end
  local marks = bisect.state(dir)
  local copied = {}
  for _, oid in ipairs(rebase.copied(dir)) do
    copied[oid] = true
  end
  for _, row in ipairs(rows.commits) do
    local kind = marks and bisect.mark_of(marks, row.data.oid)
    if kind then
      row.hint = (kind == "skip" and "skipped" or kind) .. " · " .. row.hint
      row.hl = ({ bad = "danger", good = "ok", skip = "warn" })[kind]
    end
    if copied[row.data.oid] then
      row.marked = true
      row.hint = "copied · " .. row.hint
    end
  end
  return { rows = rows.commits, tip = tip }
end

--- Remaining steps of an interactive rebase, shown above the commits.
function M.read_todo(dir, progress, rows)
  local text = u.read_file(progress.gitdir .. "/rebase-merge/git-rebase-todo") or ""
  local n = 0
  for line in text:gmatch "[^\n]+" do
    local action, abbr, subject = line:match "^(%a+) (%x+) ?(.*)$"
    if action and not line:match "^#" then
      n = n + 1
      add(rows, "todo", action .. " " .. abbr:sub(1, 7) .. " " .. subject, "todo", abbr, "todo-" .. n, "warn")
    end
  end
end

local function clean(dir)
  local records = status(dir)
  need(#records == 0, "Commit or stash local changes first")
  local p = u.progress(dir)
  need(not p, ("A %s is in progress: continue or abort it first"):format(p and p.kind or ""))
end

--- Identity of a worktree file as the user saw it when confirming a discard:
--- the kind plus a hash of its bytes (or of the link target), so a same-size
--- edit with a restored mtime still counts as a change.
function M.fingerprint(dir, row)
  local path = row and row.name and dir .. "/" .. row.name
  local stat = path and vim.uv.fs_lstat(path)
  if not stat then
    return "absent"
  end
  if stat.type == "link" then
    return "link:" .. vim.fn.sha256(vim.uv.fs_readlink(path) or "")
  elseif stat.type ~= "file" then
    return stat.type
  end
  local f = io.open(path, "rb")
  if not f then
    return "unreadable"
  end
  local bytes = f:read "*a"
  f:close()
  return "file:" .. vim.fn.sha256(bytes)
end

local function file_action(dir, action, row, opts)
  local rows = groups()
  files(dir, rows)
  local allowed = action == "stage" and { "untracked", "unstaged", "conflicts" }
    or action == "unstage" and { "staged" }
    or { "unstaged", "untracked" }
  for _, group in ipairs(allowed) do
    for _, current in ipairs(rows[group]) do
      if row and row.group == group and row.name == current.data.name then
        local path = row.name
        if action == "discard" and opts and opts.sig and opts.sig ~= M.fingerprint(dir, row) then
          error("This file changed after you confirmed; refresh Home and review it again", 0)
        end
        if action == "stage" then
          if group == "conflicts" then
            local left = conflict.remaining(dir, path)
            need(
              left == 0,
              ("%d conflict hunk%s left in this file: resolve them first"):format(left, left == 1 and "" or "s")
            )
          end
          return run(dir, "--literal-pathspecs", "add", "--", path)
        elseif action == "unstage" then
          if not git.has_commits(dir) then
            return run(dir, "--literal-pathspecs", "rm", "--cached", "--", path)
          end
          return run(dir, "--literal-pathspecs", "restore", "--staged", "--", path)
        elseif group == "untracked" then
          local stat = vim.uv.fs_lstat(dir .. "/" .. path)
          need(stat and (stat.type == "file" or stat.type == "link"), "Not an untracked file")
          return run(dir, "--literal-pathspecs", "clean", "-f", "--", path)
        else
          -- `git restore` can recursively remove an untracked directory in
          -- order to recreate the tracked file that used to occupy its path.
          local stat = vim.uv.fs_lstat(dir .. "/" .. path)
          need(
            not stat or stat.type == "file" or stat.type == "link",
            "Refusing to replace a directory or special file"
          )
          local parent = vim.fs.dirname(path)
          while parent and parent ~= "." do
            stat = vim.uv.fs_lstat(dir .. "/" .. parent)
            need(not stat or stat.type == "directory", "Refusing to replace a parent path")
            parent = vim.fs.dirname(parent)
          end
          return run(dir, "--literal-pathspecs", "restore", "--worktree", "--", path)
        end
      end
    end
  end
  error("Select a current " .. table.concat(allowed, " or ") .. " file", 0)
end

local function verify_ref(dir, row)
  need(row and row.ref and row.oid, "Select a ref first")
  need(
    git.line(dir, "rev-parse", "--verify", "--end-of-options", row.ref) == row.oid,
    "The selected ref changed; refresh Home"
  )
end

local function in_groups(row, ...)
  need(row and vim.tbl_contains({ ... }, row.group), "That action does not apply to the selected row")
end

local function current_branch(dir)
  local name = git.line(dir, "symbolic-ref", "--quiet", "--short", "HEAD")
  need(name ~= "", "Not on a branch")
  return name
end

--- History, conflict, tag and remote actions. Every one validates its row
--- against the repository again: a row is a hint, never an authority.
local EXT = {}

-- "stop" is the rebase action `edit`: pause at the commit for amending.
for _, kind in ipairs { "reword", "squash", "fixup", "drop", "stop", "move_up", "move_down" } do
  EXT[kind] = function(dir, row, opts)
    in_groups(row, "commits")
    verify_ref(dir, row)
    return rebase.simple(dir, kind == "stop" and "edit" or kind, row.oid, opts)
  end
end
EXT.rebase_run = function(dir, _, opts)
  return rebase.start(dir, opts.base, opts.entries)
end
EXT.fixup_commit = function(dir, row)
  in_groups(row, "commits")
  verify_ref(dir, row)
  return rebase.fixup_commit(dir, row.oid)
end
EXT.op = function(dir, _, opts)
  return rebase.control(dir, opts.op)
end
EXT.copy_pick = function(dir, row)
  in_groups(row, "commits", "reflog")
  verify_ref(dir, row)
  return { copied = rebase.toggle_copy(dir, row.oid) }
end
EXT.paste = function(dir)
  return rebase.paste(dir)
end
EXT.reset_copied = function(dir)
  rebase.reset_copied(dir)
  return {}
end
EXT.ours = function(dir, row)
  in_groups(row, "conflicts")
  return conflict.take(dir, row.name, "ours")
end
EXT.theirs = function(dir, row)
  in_groups(row, "conflicts")
  return conflict.take(dir, row.name, "theirs")
end
EXT.undo = function(dir)
  return reflog.undo(dir)
end
EXT.redo = function(dir)
  return reflog.redo(dir)
end
EXT.tag = function(dir, row, opts)
  in_groups(row, "commits", "reflog", "local_refs", "remote_refs", "tags")
  verify_ref(dir, row)
  return remote.tag(dir, row.oid, opts.name, opts.message)
end
EXT.delete_tag = function(dir, row, opts)
  in_groups(row, "tags")
  verify_ref(dir, row)
  return remote.delete_tag(dir, row.name, opts.remote)
end
EXT.delete_remote_branch = function(dir, row)
  in_groups(row, "remote_refs")
  verify_ref(dir, row)
  return remote.delete_remote_branch(dir, row.name)
end
EXT.push_tag = function(dir, row, opts)
  in_groups(row, "tags")
  verify_ref(dir, row)
  return remote.push_tag(dir, row.name, opts.remote)
end
EXT.push = function(dir, row, opts)
  if row then
    in_groups(row, "local_refs")
    verify_ref(dir, row)
  end
  return remote.push(dir, row and row.name or current_branch(dir), opts and opts.remote)
end
EXT.force_push = function(dir, row)
  if row then
    in_groups(row, "local_refs")
    verify_ref(dir, row)
  end
  return remote.force_push(dir, row and row.name or current_branch(dir))
end
EXT.pull = function(dir)
  return remote.pull(dir)
end
EXT.fetch = function(dir, _, opts)
  return remote.fetch(dir, opts and opts.remote)
end
EXT.upstream_set = function(dir, row, opts)
  in_groups(row, "local_refs")
  verify_ref(dir, row)
  return remote.set_upstream(dir, row.name, opts.remote_ref)
end
EXT.upstream_unset = function(dir, row)
  in_groups(row, "local_refs")
  verify_ref(dir, row)
  return remote.set_upstream(dir, row.name, nil)
end
EXT.upstream_from = function(dir, row)
  in_groups(row, "remote_refs")
  verify_ref(dir, row)
  return remote.set_upstream(dir, current_branch(dir), row.name)
end
EXT.upstream_reset = function(dir, row)
  in_groups(row, "local_refs")
  verify_ref(dir, row)
  return remote.reset_to_upstream(dir, row.name)
end
local function remote_row(dir, row)
  in_groups(row, "remotes")
  need(remote.list(dir) and #vim.tbl_filter(function(r)
    return r.name == row.name
  end, remote.list(dir)) == 1, "The remote changed; refresh Home")
end
EXT.remote_add = function(dir, _, opts)
  return remote.add(dir, opts.name, opts.url)
end
EXT.remote_rename = function(dir, row, opts)
  remote_row(dir, row)
  return remote.rename(dir, row.name, opts.name)
end
EXT.remote_remove = function(dir, row)
  remote_row(dir, row)
  return remote.remove(dir, row.name)
end
EXT.remote_url = function(dir, row, opts)
  remote_row(dir, row)
  return remote.set_url(dir, row.name, opts.url)
end
EXT.remote_fetch = function(dir, row)
  remote_row(dir, row)
  return remote.fetch(dir, row.name)
end

for name, fn in pairs(require("git-gud.git.extra").handlers { in_groups = in_groups, verify_ref = verify_ref }) do
  EXT[name] = fn
end

function M.apply(dir, action, row, opts)
  if EXT[action] then
    return EXT[action](dir, row, opts or {})
  end
  opts = opts or {}
  if action == "stage" or action == "unstage" or action == "discard" then
    return file_action(dir, action, row, opts)
  elseif action == "stage_all" then
    return run(dir, "add", "-A", "--", ".")
  elseif action == "commit" then
    need(type(opts.message) == "string" and vim.trim(opts.message) ~= "", "Write a commit message first")
    local args = { "commit", "-m", opts.message }
    if opts.amend then
      args[#args + 1] = "--amend"
    end
    if opts.skip_hooks then
      args[#args + 1] = "--no-verify"
    end
    return run(dir, unpack(args))
  elseif action == "stash_new" then
    local args = { "stash", "push", "-m", opts.message or "" }
    if opts.untracked then
      args[#args + 1] = "--include-untracked"
    end
    return run(dir, unpack(args))
  end
  verify_ref(dir, row)
  if action == "new_branch" or action == "rename" then
    local name = opts.name
    need(
      type(name) == "string"
        and name:sub(1, 1) ~= "-"
        and git.line(dir, "check-ref-format", "--branch", name) == name
        and name ~= "",
      "Invalid branch name"
    )
    if action == "new_branch" then
      return run(dir, "branch", "--", name, row.oid)
    end
    need(row.group == "local_refs", "Select a local branch")
    return run(dir, "branch", "-m", "--", row.name, name)
  elseif action == "delete_branch" then
    need(row.group == "local_refs", "Select a local branch")
    return run(dir, "branch", "-d", "--", row.name)
  elseif action == "stash_drop" or action == "stash_pop" or action == "stash_apply" then
    need(row.group == "stashes", "Select a stash")
    if action ~= "stash_drop" then
      clean(dir)
    end
    return run(dir, "stash", action:sub(7), row.ref)
  end
  clean(dir)
  if action == "switch" and row.group == "local_refs" then
    return run(dir, "switch", "--no-overwrite-ignore", "--", row.name)
  elseif action == "switch" and row.group == "remote_refs" then
    return run(dir, "switch", "--no-overwrite-ignore", "--track", "--", row.ref)
  elseif action == "switch" or action == "checkout" then
    return run(dir, "switch", "--no-overwrite-ignore", "--detach", row.oid)
  elseif action == "reset" or action == "reset_mixed" or action == "reset_hard" then
    if action == "reset_hard" then
      -- A hard reset rewrites tracked files, and would silently replace an
      -- ignored file that the target commit tracks.
      need(run(dir, "ls-files", "--others", "--ignored", "--exclude-standard") == "", "Move ignored files aside first")
    end
    return run(
      dir,
      "reset",
      action == "reset" and "--soft" or action == "reset_mixed" and "--mixed" or "--hard",
      row.oid
    )
  elseif action == "merge" then
    return run(dir, "merge", "--no-edit", "--no-overwrite-ignore", row.ref)
  elseif action == "rebase" or action == "revert" then
    -- Neither command has checkout's --no-overwrite-ignore switch.
    need(run(dir, "ls-files", "--others", "--ignored", "--exclude-standard") == "", "Move ignored files aside first")
    if action == "rebase" then
      return run(dir, "rebase", "--no-autostash", row.oid)
    end
    return run(dir, "revert", "--no-edit", row.oid)
  end
  error("Unknown Home action: " .. action)
end

return M
