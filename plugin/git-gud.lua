-- Defines the user commands at startup without loading the plugin's Lua modules.
-- Everything heavy is required inside the callbacks, so a lazy.nvim
-- `cmd = { "GitGud", ... }` stub and this file agree on the same entry points.
if vim.g.loaded_git_gud then
  return
end
vim.g.loaded_git_gud = true

vim.api.nvim_create_user_command("GitGud", function(args)
  require("git-gud.commands").dispatch(args.fargs, args.bang)
end, {
  nargs = "*",
  bang = true,
  desc = "git-gud.nvim: uncommitted vs HEAD in lazydiff, or a subcommand",
  complete = function(arglead, cmdline, pos)
    return require("git-gud.commands").complete(arglead, cmdline, pos)
  end,
})

--- name, API function, what it does
local SIMPLE = {
  { "GitGudRaw", "raw", "plain-text diff of the branch against origin main/master" },
  { "GitGudYankLink", "yank_link", "yank the web URL of the commit under the cursor" },
  { "GitGudOpenRepo", "open_repo", "open the repo's web page" },
  { "GitGudWeb", "web", "open the last diff shown on the web" },
}
for _, c in ipairs(SIMPLE) do
  vim.api.nvim_create_user_command(c[1], function()
    require("git-gud")[c[2]]()
  end, { desc = "git-gud.nvim: " .. c[3] })
end

vim.api.nvim_create_user_command("GitGudPick", function(args)
  require("git-gud").pick { menu = not args.bang }
end, { bang = true, desc = "git-gud.nvim: fetch, then the diff menu (! shows the trunk diff directly)" })
