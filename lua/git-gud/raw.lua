--- A range as a plain unified diff in a scratch buffer in its own tab, for
--- grepping, yanking or piping. `q` closes the tab. This is not a lazydiff view.
local git = require "git-gud.git"
local ui = require "git-gud.ui"

local M = {}

--- @param cwd string
--- @param range string anything `git diff` takes
function M.show(cwd, range)
  local res = git.run(cwd, "--no-pager", "diff", range)
  if res.code ~= 0 then
    local why = vim.trim(res.stderr)
    ui.error_popup("git diff failed.\n\n" .. (why ~= "" and why or ("exited " .. tostring(res.code))), " git diff ")
    return
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(res.stdout, "\n", { trimempty = true }))
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "diff"
  pcall(vim.api.nvim_buf_set_name, buf, "git diff " .. range)

  vim.cmd "tabnew"
  vim.api.nvim_win_set_buf(0, buf)
  vim.keymap.set("n", "q", "<cmd>tabclose<CR>", { buffer = buf, nowait = true, silent = true, desc = "close diff" })
end

return M
