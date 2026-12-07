--- Puts the plugins git-gud.nvim needs on the runtimepath for the tests, from
--- (in order) an env var, a sibling checkout (../<name>, how the config lays
--- them out), the lazy.nvim data dir, and a git-ignored clone in .tests/.
--- lazydiff.nvim is optional here: the specs stub it, and only the smoke test
--- wants the real thing.
local M = {}

local DEPS = {
  { name = "plenary.nvim", env = "PLENARY_DIR", url = "https://github.com/nvim-lua/plenary.nvim", required = true },
  { name = "popup.nvim", env = "POPUP_DIR", url = "https://github.com/hosua/popup.nvim", required = true },
  { name = "lazydiff.nvim", env = "LAZYDIFF_DIR", url = "https://github.com/hosua/lazydiff.nvim", required = false },
}

local function exists(p)
  return p and p ~= "" and vim.uv.fs_stat(p) ~= nil
end

--- @param root string the plugin checkout
--- @return table<string, string> found name -> path
function M.setup(root)
  local found = {}
  for _, dep in ipairs(DEPS) do
    local candidates = {
      vim.env[dep.env],
      vim.fs.normalize(root .. "/../" .. dep.name),
      vim.fs.normalize(root .. "/../" .. dep.name:gsub("%.nvim$", ".vim")),
      vim.fn.stdpath "data" .. "/lazy/" .. dep.name,
      root .. "/.tests/" .. dep.name,
    }
    for _, p in ipairs(candidates) do
      if exists(p) then
        found[dep.name] = p
        break
      end
    end
    if not found[dep.name] and dep.required then
      local target = root .. "/.tests/" .. dep.name
      vim.fn.system { "git", "clone", "--depth=1", dep.url, target }
      if exists(target) then
        found[dep.name] = target
      end
    end
    if found[dep.name] then
      vim.opt.runtimepath:append(found[dep.name])
    elseif dep.required then
      io.stderr:write(("FATAL: %s not found; set %s or clone it next to this repo\n"):format(dep.name, dep.env))
      os.exit(2)
    end
  end
  vim.cmd "runtime plugin/plenary.vim"
  return found
end

--- A stand-in for lazydiff that records every call, for specs.
--- @return table stub, table[] calls
function M.stub_lazydiff()
  local calls, open = {}, false
  local stub = {}
  local function record(name)
    return function(...)
      calls[#calls + 1] = { name = name, args = { ... } }
      if name == "close" then
        open = false
      elseif name ~= "setup" then
        open = true
      end
    end
  end
  for _, name in ipairs { "setup", "open", "diff", "show", "staged", "branch", "worktree", "patch", "close" } do
    stub[name] = record(name)
  end
  stub.is_open = function()
    return open
  end
  stub.toggle = function(opts)
    calls[#calls + 1] = { name = "toggle", args = { opts } }
    open = not open
  end
  return stub, calls
end

return M
