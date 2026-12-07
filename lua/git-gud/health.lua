--- :checkhealth git-gud
local M = {}

function M.check()
  local h = vim.health
  h.start "git-gud.nvim"
  if vim.fn.has "nvim-0.11" == 1 then
    h.ok("Neovim " .. tostring(vim.version()))
  else
    h.error "Neovim >= 0.11 is required"
  end
  -- Which copy is loaded matters when a dev checkout and a lazy clone coexist.
  local src = debug.getinfo(require("git-gud").setup, "S").source:gsub("^@", "")
  h.info("loaded from " .. vim.fn.fnamemodify(src, ":~"))

  if vim.fn.executable "git" == 1 then
    h.ok(vim.trim(vim.fn.system { "git", "--version" }))
  else
    h.error("git is not on PATH", "Install git.")
  end

  for _, dep in ipairs(require("git-gud.deps").missing()) do
    h.error(("%s is not loadable (%s)"):format(dep.repo, dep.err), "Add it to the lazy.nvim spec dependencies.")
  end
  for _, mod in ipairs { "lazydiff", "popup", "plenary.job" } do
    if pcall(require, mod) then
      h.ok(("require(%q) works"):format(mod))
    end
  end
  if vim.fn.executable "lazydiff" == 1 then
    h.ok "lazydiff is on PATH"
  else
    h.warn("lazydiff is not on PATH", "lazydiff.nvim may need it; see its :checkhealth lazydiff.")
  end

  local git = require "git-gud.git"
  local cwd = git.repo_cwd()
  if not git.is_repo(cwd) then
    h.info("not inside a git repository (" .. cwd .. "), so no origin to inspect")
    return
  end
  local link = require "git-gud.link"
  local url, err = link.repo_url(cwd)
  if url then
    local name = link.provider(url, cwd)
    h.ok(("origin web page %s (provider %s)"):format(url, name))
  else
    h.warn("no web page for this repo: " .. (err or "unknown"))
  end
  local trunk = git.resolve_base(cwd)
  if trunk then
    h.ok("trunk is " .. trunk)
  else
    h.warn "no trunk found (origin/HEAD, origin/main, origin/master)"
  end
end

return M
