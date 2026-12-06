--- Phase 2c mutations for Home: custom patches, bisect, worktrees and
--- submodules. Every handler validates its row against the repository again;
--- a row is a hint, never an authority.
local patch = require "git-gud.git.patch"
local bisect = require "git-gud.git.bisect"
local worktree = require "git-gud.git.worktree"
local submodule = require "git-gud.git.submodule"
local u = require "git-gud.git.util"
local need = u.need
local M = {}

local REFS = { "commits", "reflog", "local_refs", "remote_refs", "tags" }

--- @param h { in_groups: fun(row: table, ...), verify_ref: fun(dir: string, row: table) }
function M.handlers(h)
  local X = {}

  for name, opts in pairs {
    patch_apply = {},
    patch_reverse = { reverse = true },
  } do
    X[name] = function(dir, _, o)
      return patch.apply(dir, { reverse = opts.reverse, sig = o and o.sig })
    end
  end
  for name, op in pairs {
    patch_remove = "remove",
    patch_index = "index",
    patch_new_commit = "new_commit",
    patch_new_commit_before = "new_commit_before",
    patch_existing = "existing",
  } do
    X[name] = function(dir, _, o)
      o = o or {}
      return patch.rewrite(dir, { op = op, sig = o.sig, message = o.message, target = o.target })
    end
  end
  --- Replace the working copy of one file with its version in a commit.
  X.file_checkout = function(dir, row, o)
    h.in_groups(row, "commits", "reflog")
    h.verify_ref(dir, row)
    local path = o and o.path
    local listed = false
    for _, f in ipairs(patch.files(dir, row.oid)) do
      listed = listed or f.path == path
    end
    need(listed, "That file is not part of the commit")
    local stat = vim.uv.fs_lstat(dir .. "/" .. path)
    need(not stat or stat.type == "file" or stat.type == "link", "Refusing to replace a directory or special file")
    return u.run(dir, "--literal-pathspecs", "restore", "--source=" .. row.oid, "--worktree", "--", path)
  end
  X.patch_reset = function(dir)
    patch.reset(dir)
    return {}
  end

  X.bisect_start = function(dir)
    return bisect.start(dir)
  end
  --- Start and mark in one step; a refused mark leaves no bisect behind.
  X.bisect_begin = function(dir, row, o)
    h.in_groups(row, unpack(REFS))
    h.verify_ref(dir, row)
    need(o and (o.kind == "good" or o.kind == "bad"), "Choose good or bad")
    bisect.start(dir)
    local success, result = pcall(bisect.mark, dir, o.kind, row.oid)
    if not success then
      pcall(bisect.reset, dir)
      error(result, 0)
    end
    return result
  end
  X.bisect_reset = function(dir)
    return bisect.reset(dir)
  end
  for _, kind in ipairs { "good", "bad", "skip" } do
    X["bisect_" .. kind] = function(dir, row)
      h.in_groups(row, unpack(REFS))
      h.verify_ref(dir, row)
      return bisect.mark(dir, kind, row.oid)
    end
  end

  X.worktree_add = function(dir, row, o)
    h.in_groups(row, "commits", "reflog", "local_refs", "remote_refs", "tags", "stashes")
    h.verify_ref(dir, row)
    return worktree.add(dir, { path = o and o.path, branch = o and o.branch, base = row.oid })
  end
  X.worktree_remove = function(dir, row)
    h.in_groups(row, "worktrees")
    return worktree.remove(dir, row.name)
  end

  X.submodule_update = function(dir, row)
    h.in_groups(row, "submodules")
    return submodule.update(dir, row.name)
  end
  X.submodule_init = X.submodule_update
  X.submodule_bulk = function(dir, _, o)
    return submodule.bulk(dir, o and o.kind)
  end
  X.submodule_url = function(dir, row, o)
    h.in_groups(row, "submodules")
    return submodule.set_url(dir, row.name, o and o.url)
  end
  X.submodule_add = function(dir, _, o)
    return submodule.add(dir, o and o.url, o and o.path)
  end
  X.submodule_remove = function(dir, row)
    h.in_groups(row, "submodules")
    return submodule.remove(dir, row.name)
  end
  return X
end

return M
