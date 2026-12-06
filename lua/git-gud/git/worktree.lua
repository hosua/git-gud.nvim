--- Linked worktrees. Paths and branch names are validated before git sees
--- them, and removal never forces: a worktree with changes is refused.
local git = require "git-gud.git"
local u = require "git-gud.git.util"
local need = u.need
local M = {}

--- @class GitGudWorktree
--- @field path string
--- @field head string
--- @field branch string|nil short name
--- @field detached boolean
--- @field locked boolean
--- @field prunable boolean
--- @field main boolean the main worktree (always first)
--- @field current boolean the one `dir` belongs to

--- @return GitGudWorktree[]
function M.list(dir)
  local res = u.sys(dir, nil, "worktree", "list", "--porcelain", "-z")
  need(res.code == 0, u.failure(res))
  local top = vim.uv.fs_realpath(dir) or dir
  local out, cur = {}, nil
  for _, field in ipairs(vim.split(res.stdout, "\0", { plain = true })) do
    if field == "" then
      cur = nil
    else
      local key, value = field:match "^(%S+) ?(.*)$"
      if key == "worktree" then
        cur = { path = value, head = "", detached = false, locked = false, prunable = false, main = #out == 0 }
        cur.current = (vim.uv.fs_realpath(value) or value) == top
        out[#out + 1] = cur
      elseif cur and key == "HEAD" then
        cur.head = value
      elseif cur and key == "branch" then
        cur.branch = value:gsub("^refs/heads/", "")
      elseif cur and key == "detached" then
        cur.detached = true
      elseif cur and key == "locked" then
        cur.locked = true
      elseif cur and key == "prunable" then
        cur.prunable = true
      end
    end
  end
  return out
end

--- The worktree at `path`, or an error that tells the user to refresh.
function M.entry(dir, path)
  need(type(path) == "string" and path ~= "", "Select a worktree first")
  for _, w in ipairs(M.list(dir)) do
    if w.path == path then
      return w
    end
  end
  error("That worktree is gone; refresh Home", 0)
end

local function valid_path(dir, path)
  need(type(path) == "string" and vim.trim(path) ~= "", "Write a path for the new worktree")
  need(not path:find "[%c]" and path:sub(1, 1) ~= "-", "Invalid worktree path")
  -- A relative path starts at the repository root, so "../name" is a sibling folder.
  local abs = vim.fs.normalize(path:sub(1, 1) == "/" and path or (dir .. "/" .. path))
  -- Resolve symlinks of the deepest folder that exists, so an alias into the repository counts as inside.
  local head, tail = abs, ""
  while head ~= "/" and not vim.uv.fs_stat(head) do
    tail = "/" .. vim.fs.basename(head) .. tail
    head = vim.fs.dirname(head)
  end
  local real = (vim.uv.fs_realpath(head) or head) .. tail
  local inside = vim.uv.fs_realpath(dir) or dir
  need(
    real ~= inside and real:sub(1, #inside + 1) ~= inside .. "/",
    "A worktree cannot live inside the repository folder"
  )
  need(not vim.uv.fs_stat(abs), "That path already exists")
  need(vim.uv.fs_stat(vim.fs.dirname(abs)), "The parent folder does not exist")
  return abs
end

--- @param opts { path: string, branch?: string, base: string }
function M.add(dir, opts)
  need(git.has_commits(dir), "No commits yet")
  local base =
    vim.trim(u.sys(dir, nil, "rev-parse", "--verify", "--end-of-options", tostring(opts.base) .. "^{commit}").stdout)
  need(base ~= "" and base == opts.base, "The selected commit changed; refresh Home")
  local abs = valid_path(dir, opts.path)
  local args = { "worktree", "add" }
  local branch = opts.branch and vim.trim(opts.branch) or ""
  if branch ~= "" then
    need(
      branch:sub(1, 1) ~= "-" and u.sys(dir, nil, "check-ref-format", "--branch", branch).code == 0,
      "Invalid branch name"
    )
    need(
      u.sys(dir, nil, "show-ref", "--verify", "--quiet", "refs/heads/" .. branch).code ~= 0,
      "A branch named " .. branch .. " already exists"
    )
    vim.list_extend(args, { "-b", branch })
  else
    args[#args + 1] = "--detach"
  end
  vim.list_extend(args, { "--", abs, base })
  u.run(dir, unpack(args))
  return { path = abs }
end

--- Remove a linked worktree. Git itself refuses one with changes, untracked
--- files, submodules or a lock; there is no force.
function M.remove(dir, path)
  local w = M.entry(dir, path)
  need(not w.main, "The main worktree cannot be removed")
  need(not w.current, "This is the worktree you are in: switch to another one first")
  need(not w.locked, "That worktree is locked")
  -- `git worktree remove` deletes ignored files without asking (.env, build output).
  if vim.uv.fs_stat(w.path) then
    local ignored = u.sys(w.path, nil, "ls-files", "--others", "--ignored", "--exclude-standard", "--directory").stdout
    local list = vim.split(vim.trim(ignored), "\n", { plain = true, trimempty = true })
    need(
      #list == 0,
      ("%s holds ignored files that removing it would delete (%s%s): move or delete them first"):format(
        vim.fn.fnamemodify(w.path, ":t"),
        table.concat(vim.list_slice(list, 1, 3), ", "),
        #list > 3 and ", …" or ""
      )
    )
  end
  u.run(dir, "worktree", "remove", "--", w.path)
  return {}
end

return M
