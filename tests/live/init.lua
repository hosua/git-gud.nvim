-- Minimal init for the live checks: git-gud ($GG_ROOT), lazydiff, popup, plenary and
-- gitsigns on the runtimepath, a space leader, and a recorder in place of the
-- browser (writes each URL to $LIVE_OPEN_LOG).
local base = vim.env.LIVE_SUBMODULES
for _, p in ipairs { "plenary.nvim", "popup.nvim", "gitsigns.nvim", "lazydiff.nvim" } do
  if p == "lazydiff.nvim" and vim.env.LIVE_NO_LAZYDIFF == "1" then
    goto continue
  end
  local path = base .. "/" .. p
  if not vim.uv.fs_stat(path) then
    path = base .. "/" .. p:gsub("%.nvim$", ".vim")
  end
  vim.opt.runtimepath:append(path)
  ::continue::
end
-- The checkout under test, by path: it need not be called git-gud.nvim.
vim.opt.runtimepath:append(vim.env.GG_ROOT)
vim.cmd "runtime plugin/plenary.vim"
vim.cmd "runtime! plugin/git-gud.lua plugin/lazydiff.lua"
vim.g.mapleader = " "
vim.o.hidden = true
vim.o.swapfile = false
vim.ui.open = function(url)
  local f = io.open(vim.env.LIVE_OPEN_LOG, "a")
  f:write(url, "\n")
  f:close()
  return {
    wait = function()
      return { code = 0 }
    end,
  }, nil
end
require("gitsigns").setup {}
if vim.env.LIVE_NO_LAZYDIFF ~= "1" then
  require("lazydiff").setup {}
end
local ok, err = pcall(function()
  require("git-gud").setup {}
end)
if not ok then
  vim.g.live_setup_error = err
end
