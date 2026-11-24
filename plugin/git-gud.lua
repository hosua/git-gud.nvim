-- Defines :GitGud at startup without loading the plugin's Lua modules.
-- Everything heavy is required inside the callbacks, so a lazy.nvim
-- `cmd = { "GitGud" }` stub and this file agree on the same entry point.
if vim.g.loaded_git_gud then
  return
end
vim.g.loaded_git_gud = true

vim.api.nvim_create_user_command("GitGud", function(args)
  require("git-gud.commands").dispatch(args.fargs, args.bang)
end, {
  nargs = "*",
  bang = true,
  desc = "git-gud.vim",
  complete = function(arglead, cmdline, pos)
    return require("git-gud.commands").complete(arglead, cmdline, pos)
  end,
})
