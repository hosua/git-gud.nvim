--- Throwaway git repos for the integration specs. Every repo lives in a temp
--- dir, and git ignores the user's global and system config, so a developer's
--- hooks, signing or aliases cannot change a result.
local M = {}

vim.env.GIT_CONFIG_GLOBAL = "/dev/null"
vim.env.GIT_CONFIG_NOSYSTEM = "1"
vim.env.GIT_AUTHOR_NAME = "Test"
vim.env.GIT_AUTHOR_EMAIL = "test@example.com"
vim.env.GIT_COMMITTER_NAME = "Test"
vim.env.GIT_COMMITTER_EMAIL = "test@example.com"

--- @param cwd string
--- @return string stdout
function M.git(cwd, ...)
  local res = vim.system({ "git", ... }, { cwd = cwd, text = true }):wait()
  if res.code ~= 0 then
    error(("git %s failed in %s: %s"):format(table.concat({ ... }, " "), cwd, res.stderr), 2)
  end
  return vim.trim(res.stdout)
end

--- @param path string
--- @param content string
function M.write(path, content)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local f = assert(io.open(path, "w"))
  f:write(content)
  f:close()
end

--- Write a file and commit it.
--- @return string sha
function M.commit(cwd, file, content, message)
  M.write(cwd .. "/" .. file, content)
  M.git(cwd, "add", file)
  M.git(cwd, "commit", "-q", "-m", message or ("edit " .. file))
  return M.git(cwd, "rev-parse", "HEAD")
end

--- A repo on branch main with one commit.
--- @param dir string
--- @return string dir
function M.init(dir)
  vim.fn.mkdir(dir, "p")
  M.git(dir, "init", "-q", "-b", "main")
  M.commit(dir, "a.txt", "one\n", "first")
  return dir
end

--- A work repo cloned from a bare "origin" that has one commit on main.
--- @param root string temp dir
--- @return string work, string origin
function M.with_origin(root)
  local seed = M.init(root .. "/seed")
  local origin = root .. "/origin.git"
  M.git(root, "clone", "-q", "--bare", seed, origin)
  M.git(root, "clone", "-q", origin, root .. "/work")
  return root .. "/work", origin
end

return M
