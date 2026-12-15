-- Init for docs/tapes/home.tape: this checkout, plenary.nvim, popup.nvim and
-- opentui.nvim (SMOKE_PLENARY_DIR, SMOKE_POPUP_DIR, OPENTUI_DIR) on the
-- runtimepath. No user config, no real data.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:gsub("^@", ""), ":p:h:h:h")
vim.opt.runtimepath:prepend(root)
for name, env in pairs {
  ["plenary.nvim"] = "SMOKE_PLENARY_DIR",
  ["popup.nvim"] = "SMOKE_POPUP_DIR",
  ["opentui.nvim"] = "OPENTUI_DIR",
} do
  local p = vim.env[env]
  if p and p ~= "" and vim.uv.fs_stat(p) then
    vim.opt.runtimepath:append(p)
  else
    vim.opt.runtimepath:append(root .. "/../" .. name)
  end
end
vim.cmd "runtime plugin/plenary.vim"
vim.cmd "runtime plugin/git-gud.lua"
vim.g.mapleader = " "
vim.o.swapfile = false
vim.o.cmdheight = 1
require("git-gud").setup {}
