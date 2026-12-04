--- Full repository state for before/after comparisons in adversarial specs:
--- status, refs, HEAD, stash, index, worktree bytes and in-progress markers.
local M = {}

local function try(d, ...)
  return vim.system({ "git", ... }, { cwd = d, text = true }):wait()
end

local function tree(d)
  local out = {}
  local function walk(dir, rel)
    for name, typ in vim.fs.dir(dir) do
      if name ~= ".git" then
        local p, r = dir .. "/" .. name, rel .. name
        if typ == "directory" then
          walk(p, r .. "/")
        elseif typ == "link" then
          out[r] = "-> " .. tostring(vim.uv.fs_readlink(p))
        else
          local f = io.open(p, "rb")
          out[r] = f and f:read "*a" or "?"
          if f then
            f:close()
          end
        end
      end
    end
  end
  walk(d, "")
  return out
end

local function markers(d)
  local out = {}
  for _, m in ipairs { "MERGE_HEAD", "REBASE_HEAD", "REVERT_HEAD", "CHERRY_PICK_HEAD", "rebase-merge", "rebase-apply" } do
    out[m] = vim.uv.fs_stat(d .. "/.git/" .. m) ~= nil
  end
  return out
end

local function state(d)
  return {
    status = try(d, "status", "--porcelain=v2", "--branch", "-uall").stdout,
    refs = try(d, "for-each-ref", "--format=%(refname) %(objectname)").stdout,
    head = try(d, "rev-parse", "-q", "--verify", "HEAD").stdout,
    sym = try(d, "symbolic-ref", "-q", "HEAD").stdout,
    stash = try(d, "stash", "list").stdout,
    index = try(d, "ls-files", "-s").stdout,
    files = tree(d),
    markers = markers(d),
  }
end

M.try, M.tree, M.markers, M.state = try, tree, markers, state

return M
