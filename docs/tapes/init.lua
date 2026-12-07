-- Init for the README tapes: the demo copies of git-gud.nvim, lazydiff.nvim,
-- popup.nvim, plenary.nvim and gitsigns.nvim under /tmp/git-gud-demo, a space
-- leader, and a recorder in place of the browser.
local d = "/tmp/git-gud-demo"
for _, p in ipairs { "plenary.nvim", "popup.nvim", "gitsigns.nvim", "lazydiff.nvim", "git-gud.nvim" } do
  vim.opt.runtimepath:append(d .. "/" .. p)
end
vim.cmd "runtime plugin/plenary.vim"
vim.cmd "runtime! plugin/git-gud.lua plugin/lazydiff.lua"
vim.g.mapleader = " "
vim.o.swapfile = false
vim.o.cmdheight = 1
vim.ui.open = function(url)
  local f = io.open(d .. "/opened.log", "a")
  f:write(url, "\n")
  f:close()
  return {
    wait = function()
      return { code = 0 }
    end,
  }, nil
end
require("gitsigns").setup {}
require("lazydiff").setup {}
require("git-gud").setup {}
