--- Repository snapshots and mutations for Home. All paths are relative to the
--- repository root; row data never comes from parsing the displayed label.
local git = require "git-gud.git"
local M = {}

--- Refuse with a plain message. `assert` in Neovim prefixes file:line, which
--- would reach the user's notice.
local function need(cond, msg)
  if not cond then
    error(msg, 0)
  end
  return cond
end

--- Git writes CONFLICT lines to stdout and the reason to stderr; show both.
local function failure(res)
  local parts = {}
  for _, text in ipairs { res.stdout or "", res.stderr or "" } do
    text = vim.trim(text)
    if text ~= "" then
      parts[#parts + 1] = text
    end
  end
  if #parts == 0 then
    return "git command failed"
  end
  local lines = vim.split(table.concat(parts, "\n"), "\n", { plain = true })
  if #lines > 14 then
    lines = vim.list_slice(lines, 1, 14)
    lines[#lines + 1] = "…"
  end
  return table.concat(lines, "\n")
end

local function run(dir, ...)
  local res = git.run(dir, ...)
  if res.code ~= 0 then
    error(failure(res), 0)
  end
  return res.stdout
end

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
    error(failure(res), 0)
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
  }
end

function M.read(dir)
  local rows = groups()
  local header = files(dir, rows)
  for _, state in ipairs {
    { "MERGE_HEAD", "merge" },
    { "rebase-merge", "rebase" },
    { "rebase-apply", "rebase" },
    { "REVERT_HEAD", "revert" },
    { "CHERRY_PICK_HEAD", "cherry-pick" },
  } do
    local path = git.line(dir, "rev-parse", "--git-path", state[1])
    if path:sub(1, 1) ~= "/" then
      path = dir .. "/" .. path
    end
    if vim.uv.fs_stat(path) then
      header = header .. " · " .. state[2] .. " in progress"
      break
    end
  end
  if git.has_commits(dir) then
    local log = run(
      dir,
      "log",
      "--max-count=" .. require("git-gud.config").get().log_count,
      "--no-show-signature",
      "--format=%H%x09%h%x09%ar%x09%an%x09%d%x09%s"
    )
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
  return { header = header, rows = rows }
end

local function clean(dir)
  local records = status(dir)
  need(#records == 0, "Commit or stash local changes first")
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

function M.apply(dir, action, row, opts)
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
