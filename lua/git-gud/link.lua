--- Web links for the repo you are in, on whatever host `origin` points at.
---
--- open_repo() opens the repo's web page in the default browser (vim.ui.open,
--- so xdg-open on Linux). The page comes from the `origin` remote, or the first
--- remote when there is no origin, rewritten from its ssh or git form to a web
--- URL. It needs no gh or other host CLI.
---
--- The page paths depend on the host (see link/providers.lua). The provider is
--- guessed from the host name, or pinned with
--- `git config git-gud.provider github|gitea|gitlab|bitbucket|sourcehut`.
--- The old `nvim.provider` key is still read when `git-gud.provider` is unset.
---
--- A commit that is on no remote branch yet still gets its URL, with a warning
--- that the page will 404 until it is pushed.
local commit = require "git-gud.link.commit"
local git = require "git-gud.git"
local providers = require "git-gud.link.providers"
local remote = require "git-gud.link.remote"
local ui = require "git-gud.ui"

local M = {}

local TITLE = " git link "

M.to_url = remote.to_url

local function fail(msg)
  vim.schedule(function()
    ui.error_popup(msg, TITLE)
  end)
end

--- Yank to the unnamed register, and to the system clipboard when one exists.
local function yank(text)
  vim.fn.setreg('"', text)
  pcall(vim.fn.setreg, "+", text)
end

--- Is the commit on any remote branch yet? A page for one that is not shows an
--- error until it is pushed.
--- @return boolean
local function pushed(cwd, sha)
  return git.line(cwd, "branch", "-r", "--contains", sha) ~= ""
end

--- `ssh -G` prints the config ssh would use for a host, so a ~/.ssh/config
--- alias like `github-work` resolves to `github.com`.
local function ssh_hostname(host)
  if vim.fn.executable "ssh" == 0 then
    return host
  end
  local out = vim.system({ "ssh", "-G", host }, { text = true }):wait()
  return out.code == 0 and out.stdout:match "\nhostname ([^\n]+)" or host
end

--- The repo's web page (https://host/owner/repo) from the `origin` remote, or
--- the first remote when there is no origin.
--- @param cwd string
--- @return string|nil url, string|nil err err says why there is no url
function M.repo_url(cwd)
  if not git.is_repo(cwd) then
    return nil, "Not inside a git repository.\n\nLooked from: " .. cwd
  end
  local remotes = vim.split(git.line(cwd, "remote"), "\n", { trimempty = true })
  if #remotes == 0 then
    return nil, "This repo has no remotes, so it has no web page to open."
  end
  local name = vim.tbl_contains(remotes, "origin") and "origin" or remotes[1]
  local raw = git.line(cwd, "remote", "get-url", name)
  local url = remote.to_url(raw, ssh_hostname)
  if not url then
    return nil, ("Remote %q points at %s, which is not a web URL."):format(name, raw)
  end
  return url
end

--- The provider pinned in git config: `git-gud.provider`, else the older
--- `nvim.provider`.
--- @return string
local function pinned_provider(cwd)
  local pinned = git.line(cwd, "config", "--get", "git-gud.provider")
  if pinned == "" then
    pinned = git.line(cwd, "config", "--get", "nvim.provider")
  end
  return pinned
end

--- @param url string the repo's web URL
--- @param cwd string
--- @return string name, table provider
function M.provider(url, cwd)
  return providers.detect(url, pinned_provider(cwd))
end

--- Web URL of a commit.
--- @return string|nil url, string|nil err
function M.commit_url(cwd, sha, path)
  local url, err = M.repo_url(cwd)
  if not url then
    return nil, err
  end
  local _, provider = M.provider(url, cwd)
  return provider.commit(url, sha) .. providers.file_anchor(provider, path)
end

--- Web URL of the compare page for two refs, or nil and why (no remote, or a
--- host with no compare page).
--- @return string|nil url, string|nil err
function M.compare_url(cwd, a, b, path)
  local url, err = M.repo_url(cwd)
  if not url then
    return nil, err
  end
  local name, provider = M.provider(url, cwd)
  if not provider.compare then
    return nil, ("%s has no compare page."):format(name)
  end
  return provider.compare(url, a, b) .. providers.file_anchor(provider, path)
end

--- Open a page and say so: a toast, yellow with `warning` when given.
local function open_page(url, lines, warning)
  local _, open_err = vim.ui.open(url)
  if open_err then
    ui.error_popup(("Could not open %s\n\n%s"):format(url, open_err), TITLE)
    return
  end
  local msg = { "Opened " .. url }
  for _, line in ipairs(lines) do
    if line then
      vim.list_extend(msg, { "", line })
    end
  end
  if warning then
    vim.list_extend(msg, { "", warning })
  end
  ui.toast(msg, { timeout_ms = warning and 6000 or 4000, level = warning and "warn" or "info" })
end

--- Yank the web URL of the commit under the cursor.
function M.yank_commit_url()
  local found, err = commit.at_cursor()
  if not found then
    return fail(err or "No commit under the cursor.")
  end
  if commit.is_uncommitted(found.sha) then
    return fail "This line is not committed yet, so it has no web link."
  end
  local url, url_err = M.commit_url(found.cwd, found.sha)
  if not url then
    return fail(url_err)
  end
  yank(url)
  local msg = "Yanked " .. url
  local level = vim.log.levels.INFO
  if not pushed(found.cwd, found.sha) then
    level = vim.log.levels.WARN
    msg = msg .. "\n" .. found.sha:sub(1, 7) .. " is not on the remote yet; the page will 404 until you push it."
  end
  vim.notify(msg, level, { title = "git link" })
end

--- Open the commit's page on the host, scrolled to `path` when the host
--- supports it.
--- @param cwd string
--- @param sha string
--- @param path string|nil file from the repo root
function M.open_commit_page(cwd, sha, path)
  local page, url_err = M.commit_url(cwd, sha, path)
  if not page then
    ui.error_popup(url_err, TITLE)
    return
  end
  local warning
  if not pushed(cwd, sha) then
    warning = sha:sub(1, 7) .. " is not on the remote yet; the page will show an error until you push it."
  end
  open_page(page, {}, warning)
end

--- Open the commit under the cursor (same lookup as yank_commit_url) on the
--- remote's web page.
function M.open_commit()
  local found, err = commit.at_cursor()
  if not found then
    ui.error_popup(err or "No commit under the cursor.", TITLE)
    return
  end
  if commit.is_uncommitted(found.sha) then
    ui.error_popup("This line is not committed yet, so it has no web page.", TITLE)
    return
  end
  M.open_commit_page(found.cwd, found.sha)
end

--- Open the page of a commit row selected in Home.
--- @param cwd string
--- @param row table|nil
function M.open_row_commit(cwd, row)
  if not (row and (row.group == "commits" or row.group == "reflog") and row.oid) then
    return ui.error_popup("Select a commit in the Log or Reflog tab first.", TITLE)
  end
  M.open_commit_page(cwd, row.oid)
end

--- One end of a compare page: a remote branch without its remote name for
--- origin/<b>, anything else as a short hash (a local branch may not exist on
--- the remote).
--- @return string|nil name, boolean pushed
function M.web_ref(cwd, rev)
  local branch = rev:match "^origin/(.+)$"
  if branch then
    return branch, true
  end
  local sha = git.line(cwd, "rev-parse", "--short", rev .. "^{commit}")
  if sha == "" then
    return nil, false
  end
  return sha, pushed(cwd, sha)
end

--- Open the compare page for from...to, scrolled to `path` when the host
--- supports it. `note` is one more line for the toast (what the page leaves out).
--- @param cwd string
--- @param from string
--- @param to string
--- @param opts { note?: string, path?: string }|nil
function M.open_compare(cwd, from, to, opts)
  opts = opts or {}
  local a, a_pushed = M.web_ref(cwd, from)
  local b, b_pushed = M.web_ref(cwd, to)
  if not a or not b then
    ui.error_popup(("Unknown revision: %s...%s"):format(from, to), TITLE)
    return
  end
  if a == b then
    ui.error_popup(("%s and %s are the same commit, so the compare page would be empty."):format(from, to), TITLE)
    return
  end
  local unpushed = {}
  for _, end_ in ipairs { { a, a_pushed }, { b, b_pushed } } do
    if not end_[2] then
      unpushed[#unpushed + 1] = end_[1]
    end
  end
  local warning
  if #unpushed > 0 then
    warning = table.concat(unpushed, " and ")
      .. (#unpushed > 1 and " are" or " is")
      .. " not on the remote yet; the page will show an error until you push it."
  end
  local page, err = M.compare_url(cwd, a, b, opts.path)
  if not page then
    ui.error_popup(err or "No web page for this repo.", TITLE)
    return
  end
  open_page(page, { opts.note }, warning)
end

--- Open the repo's web page for the buffer's repo.
function M.open_repo()
  local cwd = git.repo_cwd()
  local url, why = M.repo_url(cwd)
  if not url then
    ui.error_popup(why, " git repo ")
    return
  end
  local _, err = vim.ui.open(url)
  if err then
    ui.error_popup(("Could not open %s\n\n%s"):format(url, err), " git repo ")
    return
  end
  vim.notify("Opened " .. url, vim.log.levels.INFO, { title = "git repo" })
end

return M
