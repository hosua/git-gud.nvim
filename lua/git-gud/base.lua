--- Trunk detection, pure: which ref counts as "the upstream default branch".
local M = {}

--- origin/HEAD is a symbolic ref git clone writes. It is missing in repos where
--- origin was added by hand, until `git remote set-head origin -a` runs, so the
--- configured guesses (origin/main, origin/master) stay as a fallback.
--- @param head_ref string|nil what `symbolic-ref --short refs/remotes/origin/HEAD` printed
--- @param exists fun(ref: string): boolean
--- @param guesses string[]
--- @return string|nil ref
function M.choose(head_ref, exists, guesses)
  head_ref = vim.trim(head_ref or "")
  if head_ref ~= "" and exists(head_ref) then
    return head_ref
  end
  for _, guess in ipairs(guesses) do
    if exists(guess) then
      return guess
    end
  end
end

return M
