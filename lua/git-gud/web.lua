--- :GitGudWeb: open the last diff shown on the host's web page. The old diffview
--- panel did this on `o`/`gx`; lazydiff has no such key, so it is a command.
local link = require "git-gud.link"
local ui = require "git-gud.ui"
local viewer = require "git-gud.viewer"

local M = {}

local TITLE = " git web "

--- Which web page a shown diff maps to. Pure: `head` is the full id of HEAD.
--- @param shown GitGudShown
--- @param head string
--- @return { kind: "commit"|"compare", rev?: string, from?: string, to?: string, note?: string }|nil target
--- @return string|nil err
function M.target(shown, head)
  if shown.kind == "commit" then
    return { kind = "commit", rev = shown.rev }
  end
  if not shown.from then
    return nil, "The left side of this diff is not a commit, so there is no web page for it."
  end
  if shown.to then
    return { kind = "compare", from = shown.from, to = shown.to }
  end
  -- The right side is the working tree, which is not on the remote.
  if shown.from == "HEAD" or shown.from == head then
    return nil, "This diff is only uncommitted changes, which are not on the remote, so there is no web page for it."
  end
  return {
    kind = "compare",
    from = shown.from,
    to = "HEAD",
    note = ("Uncommitted changes are not on the remote; the page shows %s...HEAD, commits only."):format(
      shown.from:sub(1, 7)
    ),
  }
end

--- Open the last diff shown in the browser.
function M.open()
  local shown = viewer.last()
  if not shown then
    ui.error_popup("No diff has been shown yet.\n\nOpen one with :GitGud or :GitGudPick, then run this again.", TITLE)
    return
  end
  local git = require "git-gud.git"
  local target, err = M.target(shown, git.line(shown.cwd, "rev-parse", "HEAD"))
  if not target then
    ui.error_popup(err, TITLE)
    return
  end
  if target.kind == "commit" then
    link.open_commit_page(shown.cwd, target.rev)
  else
    link.open_compare(shown.cwd, target.from, target.to, { note = target.note })
  end
end

return M
