--- Default keymaps. Each key is applied from the config table, so any of them
--- can be moved or turned off (`false`), and `keymaps = false` skips all.
local M = {}

--- name -> { mode map: function, desc }. The descriptions are what which-key
--- and the user's cheatsheet show.
local ACTIONS = {
  diff = {
    fn = function()
      require("git-gud").diff()
    end,
    desc = "lazydiff: uncommitted vs HEAD",
  },
  pick = {
    fn = function()
      require("git-gud").pick()
    end,
    desc = "pick a diff (branch, commits, a..b) in lazydiff",
  },
  raw = {
    fn = function()
      require("git-gud").raw()
    end,
    desc = "diff branch against origin main/master (plain text)",
  },
  yank_link = {
    fn = function()
      require("git-gud").yank_link()
    end,
    desc = "yank web link to commit under cursor",
  },
  open_repo = {
    fn = function()
      require("git-gud").open_repo()
    end,
    desc = "open git repo in browser",
  },
  web = {
    fn = function()
      require("git-gud").web()
    end,
    desc = "open the last diff on the web",
  },
}

for name, desc in pairs { home = "open git home", commit = "commit staged files", palette = "open git command palette" } do
  ACTIONS[name] = {
    desc = desc,
    fn = function()
      require("git-gud.commands").subcommands[name]()
    end,
  }
end

local BLAME_FILETYPE = "gitsigns-blame"
local GROUP = "git-gud-blame"

--- Remove what a previous apply() made, so calling setup() twice is harmless.
local function clear(previous)
  for _, lhs in ipairs(previous) do
    pcall(vim.keymap.del, "n", lhs)
  end
  pcall(vim.api.nvim_del_augroup_by_name, GROUP)
end

local applied = {}

--- @param keymaps GitGudKeymaps|false
function M.apply(keymaps)
  clear(applied)
  applied = {}
  if keymaps == false then
    return
  end
  for name, action in pairs(ACTIONS) do
    local lhs = keymaps[name]
    if lhs then
      vim.keymap.set("n", lhs, action.fn, { desc = action.desc })
      applied[#applied + 1] = lhs
    end
  end
  if keymaps.blame_open then
    -- In the gitsigns blame panel gx opens the commit on the line in the
    -- browser instead of looking for a URL under the cursor.
    local lhs = keymaps.blame_open
    vim.api.nvim_create_autocmd("FileType", {
      group = vim.api.nvim_create_augroup(GROUP, { clear = true }),
      pattern = BLAME_FILETYPE,
      callback = function(ev)
        vim.keymap.set("n", lhs, function()
          require("git-gud").open_commit()
        end, { buffer = ev.buf, desc = "open blamed commit in browser" })
      end,
    })
  end
end

return M
