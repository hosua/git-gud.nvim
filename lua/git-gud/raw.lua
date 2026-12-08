--- A range as a plain unified diff in a scratch buffer in its own tab, for
--- grepping, yanking or piping. `q` closes the tab. This is not a lazydiff view.
--- The diff is read in the background: a big range used to freeze the editor while git ran and
--- the text was copied into a table, and the whole text stayed referenced until the next collection.
local ui = require "git-gud.ui"

local M = {}

--- @param cwd string
--- @param range string anything `git diff` takes
function M.show(cwd, range)
  local ok, err = pcall(vim.system, { "git", "--no-pager", "diff", range }, { cwd = cwd }, function(res)
    vim.schedule(function()
      M.open(range, res)
    end)
  end)
  if not ok then
    ui.error_popup("git diff failed.\n\n" .. tostring(err), " git diff ")
  end
end

--- @param range string
--- @param res { code: integer, stdout: string|nil, stderr: string|nil }
function M.open(range, res)
  if res.code ~= 0 then
    local why = vim.trim(res.stderr or "")
    ui.error_popup("git diff failed.\n\n" .. (why ~= "" and why or ("exited " .. tostring(res.code))), " git diff ")
    return
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(res.stdout or "", "\n", { plain = true, trimempty = true }))
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "diff"
  pcall(vim.api.nvim_buf_set_name, buf, "git diff " .. range)

  vim.cmd "tabnew"
  vim.api.nvim_win_set_buf(0, buf)
  vim.keymap.set("n", "q", "<cmd>tabclose<CR>", { buffer = buf, nowait = true, silent = true, desc = "close diff" })
end

return M
