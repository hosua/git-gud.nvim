--- Config: defaults, validation, and the resolved table the rest of the
--- plugin reads. The defaults table below IS the README's config section;
--- keep the two identical.
local M = {}

--- @class GitGudKeymaps
--- @field diff string|false toggle the lazydiff modal on uncommitted work vs HEAD
--- @field pick string|false fetch, then the diff menu
--- @field raw string|false plain-text diff of the branch against origin main/master
--- @field yank_link string|false yank the web URL of the commit under the cursor
--- @field open_repo string|false open the repo's web page
--- @field blame_open string|false in gitsigns-blame buffers, open the blamed commit's web page
--- @field web string|false open the last diff shown on the web (no default key)

--- @class GitGudConfig
--- @field keymaps GitGudKeymaps|false
--- @field log_count integer commits listed in the diff menu
--- @field preview_lines integer lines of a diff a Home preview pane keeps (0 = all); Enter opens the whole diff
--- @field fetch_timeout_ms integer give up on `git fetch origin` after this long
--- @field base_refs string[] trunk guesses for when origin/HEAD is not set
--- @field custom_commands table[] commands for Home: { desc, command (string or list), key?, context?, prompts?, output?, confirm? }
M.defaults = {
  viewer = "opentui",
  keymaps = {
    diff = "<leader>gd",
    pick = "<leader>gD",
    raw = "<leader>gp",
    yank_link = "<leader>gL",
    open_repo = "<leader>go",
    home = "<leader>gs",
    commit = "<leader>gc",
    palette = "<leader>g?",
    blame_open = "gx",
    web = false,
  },
  log_count = 40,
  preview_lines = 400,
  fetch_timeout_ms = 10000,
  base_refs = { "origin/main", "origin/master" },
  custom_commands = {},
}

local resolved

--- Collect "a.b.c" paths present in `user` but absent from `defaults`, so a
--- typo in the user's opts is reported instead of silently ignored.
local function unknown_keys(user, defaults, prefix, out)
  for k, v in pairs(user) do
    local path = prefix .. tostring(k)
    if defaults[k] == nil then
      out[#out + 1] = path
    elseif type(v) == "table" and type(defaults[k]) == "table" and not vim.islist(defaults[k]) then
      unknown_keys(v, defaults[k], path .. ".", out)
    end
  end
  return out
end

--- Fail with the option's full dotted name when a value has the wrong type.
local function validate(cfg)
  assert(cfg.viewer == "opentui" or cfg.viewer == "lazydiff", "git-gud: viewer must be opentui or lazydiff")
  vim.validate("git-gud: log_count", cfg.log_count, "number")
  vim.validate("git-gud: preview_lines", cfg.preview_lines, "number")
  vim.validate("git-gud: fetch_timeout_ms", cfg.fetch_timeout_ms, "number")
  vim.validate("git-gud: base_refs", cfg.base_refs, "table")
  local bad = require("git-gud.git.custom").validate(cfg.custom_commands)
  if bad then
    error(bad, 0)
  end
  if cfg.keymaps ~= false then
    vim.validate("git-gud: keymaps", cfg.keymaps, "table")
    for name, lhs in pairs(cfg.keymaps) do
      if lhs ~= false and type(lhs) ~= "string" then
        error(("git-gud: keymaps.%s must be a key string or false, got %s"):format(name, type(lhs)), 0)
      end
    end
  end
end

--- @param opts table|nil
--- @return GitGudConfig cfg, string[] unknown
function M.resolve(opts)
  opts = opts or {}
  local unknown = unknown_keys(opts, M.defaults, "", {})
  resolved = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts)
  validate(resolved)
  if package.loaded["git-gud.builtin_actions"] and package.loaded["git-gud.actions"] then
    -- the registry is already built: only the custom commands depend on the config
    require("git-gud.builtin_actions").sync_custom()
  end
  if #unknown > 0 then
    vim.notify("git-gud.nvim: unknown config key(s): " .. table.concat(unknown, ", "), vim.log.levels.WARN)
  end
  return resolved, unknown
end

--- @return GitGudConfig
function M.get()
  return resolved or M.resolve()
end

return M
