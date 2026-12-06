--- Submodules: list, init and update, change the URL, add, and remove. Names
--- and URLs are validated, every call is argv-only, and removal never forces:
--- a submodule with changes or with commits no remote has is refused.
local git = require "git-gud.git"
local u = require "git-gud.git.util"
local need = u.need
local M = {}

local function valid_url(url)
  return type(url) == "string"
    and vim.trim(url) ~= ""
    and url:sub(1, 1) ~= "-"
    and not url:find "[%c]"
    and not url:match "^ext::"
    and not url:match "^%s"
end

local function valid_path(path)
  return type(path) == "string"
    and path ~= ""
    and path:sub(1, 1) ~= "-"
    and path:sub(1, 1) ~= "/"
    and not path:find "[%c]"
    and not path:find("..", 1, true)
    and not (function()
      -- No component may be `.git` (any case): that would write into the repository's own metadata.
      for part in path:gmatch "[^/]+" do
        if part:lower() == ".git" then
          return true
        end
      end
    end)()
end

--- @class GitGudSubmodule
--- @field name string
--- @field path string relative to the repository root
--- @field url string
--- @field oid string the commit the superproject records
--- @field state string "ok", "uninitialized", "modified" (checked-out commit differs) or "conflict"

--- @return GitGudSubmodule[]
function M.list(dir)
  local by_path = {}
  local cfg = u.sys(dir, nil, "config", "-z", "--file", ".gitmodules", "--get-regexp", [[^submodule\..*\.(path|url)$]])
  for _, rec in ipairs(vim.split(cfg.stdout or "", "\0", { plain = true, trimempty = true })) do
    local k, v = rec:match "^(.-)\n(.*)$"
    local name, field = (k or ""):match "^submodule%.(.+)%.(%a+)$"
    if name then
      by_path[name] = by_path[name] or { name = name }
      by_path[name][field] = v
    end
  end
  local entries = {}
  for _, c in pairs(by_path) do
    c.url = c.url or ""
    c.path = c.path or c.name
    entries[c.path] = c
  end
  local out = {}
  local files = u.sys(dir, nil, "ls-files", "-s", "-z")
  for _, rec in ipairs(vim.split(files.stdout or "", "\0", { plain = true, trimempty = true })) do
    local mode, oid, stage, path = rec:match "^(%d+) (%x+) (%d)\t(.*)$"
    if mode == "160000" then
      local c = entries[path] or { name = path, path = path, url = "" }
      out[#out + 1] =
        { name = c.name, path = path, url = c.url, oid = oid, state = stage ~= "0" and "conflict" or "ok" }
    end
  end
  table.sort(out, function(a, b)
    return a.path < b.path
  end)
  for _, s in ipairs(out) do
    if s.state == "ok" then
      local st = u.sys(dir, nil, "submodule", "status", "--", s.path).stdout
      local c = st:sub(1, 1)
      s.state = c == "-" and "uninitialized" or c == "+" and "modified" or c == "U" and "conflict" or "ok"
    end
  end
  return out
end

--- The submodule at `path`, or an error that tells the user to refresh.
function M.entry(dir, path)
  need(valid_path(path), "Select a submodule first")
  for _, s in ipairs(M.list(dir)) do
    if s.path == path then
      return s
    end
  end
  error("That submodule is gone; refresh Home", 0)
end

--- git submodule update --init for one submodule (clones it when missing).
function M.update(dir, path)
  local s = M.entry(dir, path)
  need(s.state ~= "conflict", "Resolve the conflict in " .. s.path .. " first")
  return u.run(dir, "submodule", "update", "--init", "--", s.path)
end

--- Bulk: kind is init, update or recursive.
function M.bulk(dir, kind)
  if kind == "init" then
    return u.run(dir, "submodule", "init")
  elseif kind == "update" then
    return u.run(dir, "submodule", "update", "--init")
  elseif kind == "recursive" then
    return u.run(dir, "submodule", "update", "--init", "--recursive")
  elseif kind == "deinit" then
    -- Without --force: a submodule with local changes is refused by git.
    return u.run(dir, "submodule", "deinit", "--all")
  end
  error("Unknown bulk action", 0)
end

function M.set_url(dir, path, url)
  local s = M.entry(dir, path)
  need(valid_url(url), "Invalid submodule URL")
  u.run(dir, "submodule", "set-url", "--", s.path, url)
  u.run(dir, "submodule", "sync", "--", s.path)
  -- Staged like `submodule add` does, so a later removal is not refused for an unstaged .gitmodules.
  return u.run(dir, "add", "--", ".gitmodules")
end

function M.add(dir, url, path)
  need(valid_url(url), "Invalid submodule URL")
  need(valid_path(path), "Invalid submodule path")
  need(not vim.uv.fs_stat(dir .. "/" .. path), "That path already exists")
  return u.run(dir, "submodule", "add", "--", url, path)
end

--- The folder a submodule's repository lives in once it is checked out, or nil.
function M.dir(dir, path)
  local s = M.entry(dir, path)
  local full = dir .. "/" .. s.path
  if vim.uv.fs_stat(full .. "/.git") then
    return full
  end
end

--- Ignored files in a working tree and in every checked-out submodule below it.
local function ignored_files(dir, depth)
  local out = {}
  local res = u.sys(dir, nil, "ls-files", "--others", "--ignored", "--exclude-standard", "--directory")
  for _, f in ipairs(vim.split(vim.trim(res.stdout), "\n", { plain = true, trimempty = true })) do
    out[#out + 1] = f
  end
  if depth < 8 then
    for _, nested in ipairs(M.list(dir)) do
      if vim.uv.fs_stat(dir .. "/" .. nested.path .. "/.git") then
        for _, f in ipairs(ignored_files(dir .. "/" .. nested.path, depth + 1)) do
          out[#out + 1] = nested.path .. "/" .. f
        end
      end
    end
  end
  return out
end

--- Deinit, drop it from the index and .gitmodules, and delete its metadata.
--- Refuses when it has local changes or commits that no remote has.
function M.remove(dir, path)
  local s = M.entry(dir, path)
  need(s.state ~= "conflict", "Resolve the conflict in " .. s.path .. " first")
  local sub = M.dir(dir, s.path)
  local gd = u.gitdir(dir)
  local moddir = gd .. "/modules/" .. s.name
  if sub then
    need(not u.dirty(sub), s.path .. " has local changes: commit or discard them first")
    -- Deinit empties the folder: ignored files (.env, build output) are not in git to get back.
    local ignored = ignored_files(sub, 0)
    need(
      #ignored == 0,
      ("%s holds ignored files that removing it would delete (%s%s): move or delete them first"):format(
        s.path,
        table.concat(vim.list_slice(ignored, 1, 3), ", "),
        #ignored > 3 and ", …" or ""
      )
    )
  end
  -- Deleting .git/modules/<name> destroys its stash and every local branch and tag too.
  local function inside(...)
    if sub then
      return u.sys(sub, nil, ...)
    end
    return u.sys(dir, nil, "--git-dir=" .. moddir, ...)
  end
  if sub or vim.uv.fs_stat(moddir) then
    need(
      inside("rev-parse", "--verify", "--quiet", "refs/stash").code ~= 0,
      s.path .. " has stashed work that removing it would delete: apply or drop the stash first"
    )
    local lost =
      tonumber(vim.trim(inside("rev-list", "--count", "HEAD", "--branches", "--tags", "--not", "--remotes").stdout))
    need(
      lost == 0,
      ("%s has %s local commit%s on no remote (HEAD, branches or tags) that removing it would delete: push them first"):format(
        s.path,
        tostring(lost),
        lost == 1 and "" or "s"
      )
    )
  end
  -- A dry run first: git rm names every reason it would refuse before anything is deinitialized.
  u.run(dir, "rm", "-n", "--", s.path)
  if sub then
    u.run(dir, "submodule", "deinit", "--", s.path)
  end
  u.run(dir, "rm", "--", s.path)
  -- Only the metadata of this very submodule, only inside .git/modules.
  if s.name:find("..", 1, true) == nil and vim.uv.fs_stat(moddir) and moddir:sub(1, #gd + 9) == gd .. "/modules/" then
    vim.fn.delete(moddir, "rf")
  end
  return {}
end

return M
