-- Init for the smoke tests: this checkout, plenary.nvim and popup.nvim (from
-- SMOKE_*_DIR, a sibling or .tests/) on the runtimepath, and a lazydiff stand-in that paints what it was asked to show
-- into a buffer, so the screen proves which diff would have opened. Uses the
-- real lazydiff.nvim when LAZYDIFF_REAL=1 and it is next to this repo.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:gsub("^@", ""), ":p:h:h:h")
vim.opt.runtimepath:prepend(root)
for _, name in ipairs { "plenary.nvim", "popup.nvim" } do
  -- SMOKE_<NAME>_DIR, a sibling checkout, then the clone `make test` keeps in .tests/.
  local env = vim.env["SMOKE_" .. name:gsub("%.nvim$", ""):upper() .. "_DIR"]
  -- (ipairs stops at a nil, so the unset env var must not sit in the list)
  local candidates = { root .. "/../" .. name, root .. "/.tests/" .. name }
  if env and env ~= "" then
    table.insert(candidates, 1, env)
  end
  for _, p in ipairs(candidates) do
    if vim.uv.fs_stat(p) then
      vim.opt.runtimepath:append(p)
      break
    end
  end
end
vim.cmd "runtime plugin/plenary.vim"
vim.cmd "runtime plugin/git-gud.lua"

local function show(text)
  vim.cmd "tabnew"
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "STUB LAZYDIFF: " .. text })
  vim.bo.buftype = "nofile"
end

if vim.env.LAZYDIFF_REAL == "1" then
  local ld = root .. "/../lazydiff.nvim"
  if not vim.uv.fs_stat(ld) then
    ld = root .. "/../lazydiff.vim"
  end
  vim.opt.runtimepath:append(ld)
else
  local open = false
  package.loaded["lazydiff"] = {
    setup = function() end,
    toggle = function(o)
      if open then
        open = false
        vim.cmd "tabclose"
      else
        open = true
        show(("toggle %s %s"):format(o.mode, o.target))
      end
    end,
    is_open = function()
      return open
    end,
    diff = function(target)
      open = true
      show("diff " .. target)
    end,
    show = function(ref)
      open = true
      show("show " .. ref)
    end,
    close = function() end,
  }
end

require("git-gud").setup {}
