--- :GitGud [sub] and its completion. The other commands (:GitGudPick, :GitGudRaw,
--- :GitGudYankLink, :GitGudOpenRepo, :GitGudWeb) are defined in plugin/git-gud.lua.
local M = {}

--- @type table<string, fun(args: string[], bang: boolean)>
M.subcommands = {
  diff = function()
    require("git-gud").diff()
  end,
  smart = function()
    require("git-gud").smart()
  end,
  menu = function()
    require("git-gud").smart { force_menu = true }
  end,
  pick = function(_, bang)
    require("git-gud").pick { menu = not bang }
  end,
  raw = function()
    require("git-gud").raw()
  end,
  ["yank-link"] = function()
    require("git-gud").yank_link()
  end,
  ["open-repo"] = function()
    require("git-gud").open_repo()
  end,
  web = function()
    require("git-gud").web()
  end,
}

for _, name in ipairs { "home", "log", "branches", "stash", "commit", "palette" } do
  M.subcommands[name] = function()
    require("git-gud.screens.home").open(name ~= "home" and name or nil)
  end
end

--- @param fargs string[]
--- @param bang boolean
function M.dispatch(fargs, bang)
  local sub = fargs[1]
  if not sub then
    return M.subcommands.diff({}, bang)
  end
  local fn = M.subcommands[sub]
  if not fn then
    local names = vim.tbl_keys(M.subcommands)
    table.sort(names)
    vim.notify(
      ("git-gud.nvim: unknown subcommand %q (have: %s)"):format(sub, table.concat(names, ", ")),
      vim.log.levels.ERROR
    )
    return
  end
  fn(vim.list_slice(fargs, 2), bang)
end

--- @return string[]
function M.complete(arglead, cmdline, _)
  local words = vim.split(cmdline, "%s+")
  if #words > 2 then
    return {}
  end
  local names = vim.tbl_keys(M.subcommands)
  table.sort(names)
  return vim.tbl_filter(function(n)
    return vim.startswith(n, arglead)
  end, names)
end

return M
