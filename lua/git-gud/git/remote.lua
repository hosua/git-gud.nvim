--- Remotes, tags, upstreams and the network commands. Names and URLs are
--- validated before they reach git, every call is argv-only, and a push can
--- only force with a lease on the remote-tracking value the user was shown.
local git = require "git-gud.git"
local u = require "git-gud.git.util"
local need = u.need
local M = {}

--- @return { name: string, url: string }[]
function M.list(dir)
  local res = vim.system({ "git", "config", "-z", "--get-regexp", [[^remote\..*\.url$]] }, { cwd = dir }):wait()
  local out = {}
  for _, rec in ipairs(vim.split(res.stdout or "", "\0", { plain = true, trimempty = true })) do
    local key, url = rec:match "^(remote%..+%.url)\n(.*)$"
    local name = key and key:match "^remote%.(.+)%.url$"
    if name then
      out[#out + 1] = { name = name, url = url }
    end
  end
  table.sort(out, function(a, b)
    return a.name < b.name
  end)
  return out
end

local function exists(dir, name)
  for _, r in ipairs(M.list(dir)) do
    if r.name == name then
      return r
    end
  end
end

local function valid_name(name)
  return type(name) == "string"
    and name:match "^[%w][%w._-]*$" ~= nil
    and not name:find("..", 1, true)
    and not name:match "%.lock$"
    and not name:match "%.$"
end

local function valid_url(url)
  return type(url) == "string" and url ~= "" and url:sub(1, 1) ~= "-" and not url:find "[%c]" and not url:match "^ext::"
end

local function remote(dir, name)
  return need(exists(dir, name), "Unknown remote: " .. tostring(name))
end

--- A remote when there is one, or the user's choice (name) among several.
function M.pick_default(dir)
  local list = M.list(dir)
  return #list == 1 and list[1].name or nil, list
end

function M.add(dir, name, url)
  need(valid_name(name), "Invalid remote name")
  need(valid_url(url), "Invalid remote URL")
  need(not exists(dir, name), "A remote named " .. name .. " already exists")
  return u.run(dir, "remote", "add", "--", name, url)
end

function M.rename(dir, name, new)
  remote(dir, name)
  need(valid_name(new), "Invalid remote name")
  need(not exists(dir, new), "A remote named " .. new .. " already exists")
  return u.run(dir, "remote", "rename", "--", name, new)
end

function M.remove(dir, name)
  remote(dir, name)
  return u.run(dir, "remote", "remove", "--", name)
end

function M.set_url(dir, name, url)
  remote(dir, name)
  need(valid_url(url), "Invalid remote URL")
  return u.run(dir, "remote", "set-url", "--", name, url)
end

function M.fetch(dir, name)
  if name then
    remote(dir, name)
    return u.runenv(dir, nil, "fetch", "--", name)
  end
  need(#M.list(dir) > 0, "This repository has no remotes")
  return u.runenv(dir, nil, "fetch", "--all")
end

local function current_branch(dir)
  local name = git.line(dir, "symbolic-ref", "--quiet", "--short", "HEAD")
  need(name ~= "", "Not on a branch")
  return name
end

local function upstream(dir, branch)
  local remote_name = git.line(dir, "config", "--get", "branch." .. branch .. ".remote")
  local merge = git.line(dir, "config", "--get", "branch." .. branch .. ".merge")
  if remote_name == "" or merge == "" then
    return nil
  end
  return remote_name, (merge:gsub("^refs/heads/", ""))
end

M.upstream = upstream

function M.pull(dir)
  need(not u.progress(dir), "Finish or abort the operation in progress first")
  local branch = current_branch(dir)
  need(upstream(dir, branch), "No upstream is set for " .. branch .. ": push it or set one first")
  return u.runenv(dir, nil, "pull", "--ff-only")
end

--- Push a local branch. Without an upstream the remote must be named and
--- becomes the upstream.
function M.push(dir, branch, remote_name)
  need(
    git.run(dir, "rev-parse", "--verify", "--quiet", "--end-of-options", "refs/heads/" .. tostring(branch)).code == 0,
    "Unknown local branch"
  )
  local r, b = upstream(dir, branch)
  if r then
    remote(dir, r)
    return u.runenv(dir, nil, "push", "--", r, "refs/heads/" .. branch .. ":refs/heads/" .. b)
  end
  need(remote_name, "Choose a remote to push to")
  remote(dir, remote_name)
  return u.runenv(
    dir,
    nil,
    "push",
    "--set-upstream",
    "--",
    remote_name,
    "refs/heads/" .. branch .. ":refs/heads/" .. branch
  )
end

--- Force push with a lease on what the remote-tracking branch says now.
function M.force_push(dir, branch)
  need(
    git.run(dir, "rev-parse", "--verify", "--quiet", "--end-of-options", "refs/heads/" .. tostring(branch)).code == 0,
    "Unknown local branch"
  )
  local r, b = upstream(dir, branch)
  need(r, "No upstream is set for " .. branch)
  remote(dir, r)
  local seen = git.line(dir, "rev-parse", "--verify", "--quiet", "--end-of-options", "refs/remotes/" .. r .. "/" .. b)
  need(seen ~= "", "No remote-tracking branch to lease against: fetch first")
  return u.runenv(
    dir,
    nil,
    "push",
    "--force-with-lease=refs/heads/" .. b .. ":" .. seen,
    "--",
    r,
    "refs/heads/" .. branch .. ":refs/heads/" .. b
  )
end

--- Split "origin/feature/x" into the remote and the branch.
function M.split_remote_ref(dir, name)
  for _, r in ipairs(M.list(dir)) do
    if name:sub(1, #r.name + 1) == r.name .. "/" then
      return r.name, name:sub(#r.name + 2)
    end
  end
end

function M.delete_remote_branch(dir, name)
  local r, b = M.split_remote_ref(dir, name)
  need(r and b ~= "" and b ~= "HEAD", "Select a remote branch")
  return u.runenv(dir, nil, "push", "--delete", "--", r, "refs/heads/" .. b)
end

function M.set_upstream(dir, branch, remote_ref)
  need(
    git.run(dir, "rev-parse", "--verify", "--quiet", "--end-of-options", "refs/heads/" .. tostring(branch)).code == 0,
    "Unknown local branch"
  )
  if remote_ref == nil then
    return u.run(dir, "branch", "--unset-upstream", "--", branch)
  end
  local r, b = M.split_remote_ref(dir, remote_ref)
  need(r and b ~= "HEAD", "Select a remote branch")
  need(
    git.run(dir, "rev-parse", "--verify", "--quiet", "--end-of-options", "refs/remotes/" .. remote_ref).code == 0,
    "Unknown remote branch"
  )
  return u.run(dir, "branch", "--set-upstream-to=" .. remote_ref, "--", branch)
end

--- What resetting `branch` to its upstream would do, for the confirmation:
--- the branch, the exact upstream ref and how many local commits it drops.
--- @return { branch: string, upstream: string, current: boolean, lost: integer }
function M.upstream_plan(dir, branch)
  need(
    git.run(dir, "rev-parse", "--verify", "--quiet", "--end-of-options", "refs/heads/" .. tostring(branch)).code == 0,
    "Unknown local branch"
  )
  local up = git.line(dir, "rev-parse", "--abbrev-ref", branch .. "@{upstream}")
  need(up ~= "", "No upstream is set for " .. branch)
  local lost = tonumber(git.line(dir, "rev-list", "--count", "--end-of-options", up .. ".." .. branch)) or 0
  return {
    branch = branch,
    upstream = up,
    current = git.line(dir, "symbolic-ref", "--quiet", "--short", "HEAD") == branch,
    lost = lost,
  }
end

--- Make `branch` equal its upstream. The checked-out branch is hard-reset (the
--- worktree must be clean); any other branch only has its ref moved, which
--- touches no files. It never acts on a branch other than the one named.
function M.reset_to_upstream(dir, branch)
  local plan = M.upstream_plan(dir, branch)
  local target = git.line(dir, "rev-parse", "--verify", "--end-of-options", plan.upstream .. "^{commit}")
  need(target ~= "", "The upstream no longer exists: fetch first")
  need(not u.progress(dir), "Finish or abort the operation in progress first")
  if not plan.current then
    return u.run(dir, "branch", "-f", "--", branch, target)
  end
  need(not u.dirty(dir), "Commit or stash local changes first")
  need(u.run(dir, "ls-files", "--others", "--ignored", "--exclude-standard") == "", "Move ignored files aside first")
  return u.run(dir, "reset", "--hard", target)
end

-- Tags

local function valid_tag(dir, name)
  return type(name) == "string"
    and name ~= ""
    and name:sub(1, 1) ~= "-"
    and git.run(dir, "check-ref-format", "refs/tags/" .. name).code == 0
end

--- Create a tag at `oid`: annotated when a message is given.
function M.tag(dir, oid, name, message)
  need(valid_tag(dir, name), "Invalid tag name")
  need(
    git.run(dir, "rev-parse", "--verify", "--quiet", "--end-of-options", "refs/tags/" .. name).code ~= 0,
    "The tag " .. name .. " already exists"
  )
  oid = git.line(dir, "rev-parse", "--verify", "--end-of-options", tostring(oid) .. "^{commit}")
  need(oid ~= "", "Unknown commit")
  if message and vim.trim(message) ~= "" then
    return u.run(dir, "tag", "-a", "-m", message, "--", name, oid)
  end
  return u.run(dir, "tag", "--", name, oid)
end

function M.delete_tag(dir, name, remote_name)
  need(valid_tag(dir, name), "Invalid tag name")
  if remote_name then
    remote(dir, remote_name)
    return u.runenv(dir, nil, "push", "--delete", "--", remote_name, "refs/tags/" .. name)
  end
  return u.run(dir, "tag", "-d", "--", name)
end

function M.push_tag(dir, name, remote_name)
  need(valid_tag(dir, name), "Invalid tag name")
  need(
    git.run(dir, "rev-parse", "--verify", "--quiet", "--end-of-options", "refs/tags/" .. name).code == 0,
    "Unknown tag"
  )
  remote(dir, remote_name)
  return u.runenv(dir, nil, "push", "--", remote_name, "refs/tags/" .. name .. ":refs/tags/" .. name)
end

return M
