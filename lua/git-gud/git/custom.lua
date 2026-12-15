--- Custom commands from the user's config: validation, template expansion and
--- running. A command given as a list is run without a shell and every value
--- stays one argument; a command given as a string runs in `sh -c` and every
--- template value is shell-quoted first. Nothing here runs by itself: a command
--- only runs when its action is chosen.
local M = {}

--- Where a command applies: the Home tab it appears on and the row groups it accepts.
M.CONTEXTS = {
  files = { tab = "status", groups = { "staged", "unstaged", "untracked", "conflicts" } },
  commits = { tab = "log", groups = { "commits" } },
  branches = { tab = "branches", groups = { "local_refs", "remote_refs", "tags" } },
  stash = { tab = "stash", groups = { "stashes" } },
  reflog = { tab = "reflog", groups = { "reflog" } },
  remotes = { tab = "repo", groups = { "remotes" } },
  worktrees = { tab = "repo", groups = { "worktrees" } },
  submodules = { tab = "repo", groups = { "submodules" } },
  global = { tab = "all" },
}

local OUTPUT = { none = true, popup = true }
local PROMPTS = { input = true, confirm = true, menu = true }

--- @return string|nil error with the dotted option name
function M.validate(list)
  if type(list) ~= "table" then
    return "git-gud: custom_commands must be a list"
  end
  for i, c in ipairs(list) do
    local at = ("git-gud: custom_commands[%d]"):format(i)
    if type(c) ~= "table" then
      return at .. " must be a table"
    end
    if type(c.desc) ~= "string" or c.desc == "" then
      return at .. ".desc must be a non-empty string"
    end
    local cmd = c.command
    if type(cmd) ~= "string" and not (type(cmd) == "table" and #cmd > 0) then
      return at .. ".command must be a string or a non-empty list of strings"
    end
    if type(cmd) == "table" then
      for _, part in ipairs(cmd) do
        if type(part) ~= "string" then
          return at .. ".command must hold only strings"
        end
      end
    elseif cmd == "" then
      return at .. ".command must not be empty"
    end
    if c.key ~= nil and (type(c.key) ~= "string" or c.key == "") then
      return at .. ".key must be a key string"
    end
    if c.context ~= nil and not M.CONTEXTS[c.context] then
      return at .. ".context must be one of: " .. table.concat(vim.tbl_keys(M.CONTEXTS), ", ")
    end
    if c.output ~= nil and not OUTPUT[c.output] then
      return at .. '.output must be "none" or "popup"'
    end
    for j, p in ipairs(c.prompts or {}) do
      local pat = ("%s.prompts[%d]"):format(at, j)
      if type(p) ~= "table" or not PROMPTS[p.type] then
        return pat .. ".type must be input, confirm or menu"
      end
      if type(p.title) ~= "string" then
        return pat .. ".title must be a string"
      end
      if p.type ~= "confirm" and (type(p.key) ~= "string" or not p.key:match "^[%w_]+$") then
        return pat .. ".key must be a name made of letters, digits and _"
      end
      if p.type == "menu" and not (type(p.options) == "table" and #p.options > 0) then
        return pat .. ".options must be a non-empty list"
      end
    end
  end
end

--- Plain-text path lookup in the template environment: Row.name, Repo.dir, Prompt.Msg.
local function lookup(env, path)
  local node = env
  for part in path:gmatch "[^.]+" do
    if type(node) ~= "table" then
      return nil
    end
    node = node[part]
  end
  if type(node) == "string" or type(node) == "number" then
    return tostring(node)
  end
end

local function substitute(text, env, quote)
  local err
  local out = text:gsub("{{%s*%.([%w_.]+)%s*}}", function(path)
    local value = lookup(env, path)
    if value == nil then
      err = err or ("The command uses {{." .. path .. "}} but there is nothing to put there")
      return ""
    end
    if value:find("\0", 1, true) then
      err = err or "A value contains a NUL byte"
    end
    return quote and vim.fn.shellescape(value) or value
  end)
  return out, err
end

--- @param cmd table a validated custom command
--- @param env { Row?: table, Repo: table, Prompt?: table }
--- @return { argv?: string[], shell?: string }|nil, string|nil
function M.expand(cmd, env)
  if type(cmd.command) == "table" then
    local argv = {}
    for _, part in ipairs(cmd.command) do
      local value, err = substitute(part, env, false)
      if err then
        return nil, err
      end
      argv[#argv + 1] = value
    end
    return { argv = argv }
  end
  local text, err = substitute(cmd.command, env, true)
  if err then
    return nil, err
  end
  return { shell = text }
end

--- A one-line description for the confirmation.
function M.show(expanded)
  if expanded.argv then
    return table.concat(
      vim.tbl_map(function(a)
        return a:find "[%s'\"]" and vim.fn.shellescape(a) or a
      end, expanded.argv),
      " "
    )
  end
  return expanded.shell
end

--- Run in `dir`, never interactively. Times out after a minute.
--- @return { code: integer, stdout: string, stderr: string }
function M.run(dir, expanded)
  local argv = expanded.argv or { "sh", "-c", expanded.shell }
  local ok, proc = pcall(vim.system, argv, {
    cwd = dir,
    text = true,
    timeout = 60000,
    env = { GIT_TERMINAL_PROMPT = "0", GIT_EDITOR = "true", GIT_PAGER = "cat", PAGER = "cat" },
  })
  if not ok then
    return { code = -1, stdout = "", stderr = tostring(proc) }
  end
  local res = proc:wait()
  return { code = res.code, stdout = res.stdout or "", stderr = res.stderr or "" }
end

return M
