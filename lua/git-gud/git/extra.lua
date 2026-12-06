--- Phase 2c mutations for Home: custom patches, bisect, worktrees and
--- submodules. Every handler validates its row against the repository again;
--- a row is a hint, never an authority.
local patch = require "git-gud.git.patch"
local bisect = require "git-gud.git.bisect"
local worktree = require "git-gud.git.worktree"
local submodule = require "git-gud.git.submodule"
local u = require "git-gud.git.util"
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
  X.patch_reset = function(dir)
    patch.reset(dir)
    return {}
  end

  X.bisect_start = function(dir)
    return bisect.start(dir)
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
