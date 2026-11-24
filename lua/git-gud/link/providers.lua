--- Page paths per git host, pure. `commit` and `compare` build a page URL from
--- the repo URL, `anchor` scrolls a page to one file (nil when the host has no
--- stable anchor), and `compare` is nil when the host has no compare page.
local M = {}

M.PROVIDERS = {
  github = {
    commit = function(url, sha)
      return url .. "/commit/" .. sha
    end,
    compare = function(url, a, b)
      return ("%s/compare/%s...%s"):format(url, a, b)
    end,
    -- "diff-" and the sha256 of the path from the repo root.
    anchor = function(path)
      return "#diff-" .. vim.fn.sha256(path)
    end,
  },
  gitlab = {
    commit = function(url, sha)
      return url .. "/-/commit/" .. sha
    end,
    compare = function(url, a, b)
      return ("%s/-/compare/%s...%s"):format(url, a, b)
    end,
  },
  bitbucket = {
    commit = function(url, sha)
      return url .. "/commits/" .. sha
    end,
    -- Bitbucket shows what the first ref has that the second lacks, joined by CR.
    compare = function(url, a, b)
      return ("%s/branches/compare/%s%%0D%s"):format(url, b, a)
    end,
  },
  sourcehut = {
    commit = function(url, sha)
      return url .. "/commit/" .. sha
    end,
  },
}
-- Gitea, Forgejo, Gogs and Codeberg use GitHub's paths without its file anchors.
M.PROVIDERS.gitea = { commit = M.PROVIDERS.github.commit, compare = M.PROVIDERS.github.compare }

local KNOWN_HOSTS = {
  ["github.com"] = "github",
  ["gitlab.com"] = "gitlab",
  ["bitbucket.org"] = "bitbucket",
  ["codeberg.org"] = "gitea",
  ["git.sr.ht"] = "sourcehut",
}
local HOST_HINTS =
  { { "gitlab", "gitlab" }, { "bitbucket", "bitbucket" }, { "gitea", "gitea" }, { "forgejo", "gitea" } }

--- Which host software serves `url`: the pinned name when it is a known
--- provider, then the host name, then the Gitea (GitHub-style) paths for any
--- other host.
--- @param url string the repo's web URL
--- @param pinned string|nil value of `git config git-gud.provider`
--- @return string name, table provider
function M.detect(url, pinned)
  pinned = vim.trim(pinned or ""):lower()
  if M.PROVIDERS[pinned] then
    return pinned, M.PROVIDERS[pinned]
  end
  local host = (url:match "^%a+://([^/]+)" or ""):gsub(":%d*$", ""):lower()
  local name = KNOWN_HOSTS[host]
  if not name then
    for _, hint in ipairs(HOST_HINTS) do
      if host:find(hint[1], 1, true) then
        name = hint[2]
        break
      end
    end
  end
  name = name or "gitea"
  return name, M.PROVIDERS[name]
end

--- One file's anchor on a commit or compare page, or "" when the host has none.
--- @param provider table
--- @param path string|nil
--- @return string
function M.file_anchor(provider, path)
  if not (path and path ~= "" and provider.anchor) then
    return ""
  end
  return provider.anchor(path)
end

return M
