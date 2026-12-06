-- Init for docs/tapes/phase2c.tape: the home init plus one custom command, so its prompt can be shown.
dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:gsub("^@", ""), ":p:h") .. "/home-init.lua")
require("git-gud").setup {
  custom_commands = {
    {
      desc = "Changed files since a ref",
      command = { "git", "diff", "--name-only", "{{.Prompt.ref}}" },
      output = "popup",
      prompts = { { type = "input", title = "Since which ref?", key = "ref", default = "HEAD~2" } },
    },
  },
}
