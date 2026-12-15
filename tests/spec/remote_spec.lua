local remote = require "git-gud.link.remote"

describe("remote.to_url", function()
  local cases = {
    { "git@github.com:hosua/git-gud.nvim.git", "https://github.com/hosua/git-gud.nvim" },
    { "git@github.com:hosua/git-gud.nvim", "https://github.com/hosua/git-gud.nvim" },
    { "https://github.com/hosua/x.git", "https://github.com/hosua/x" },
    { "https://user:token@github.com/hosua/x.git", "https://github.com/hosua/x" },
    { "ssh://git@gitlab.com/group/sub/repo.git", "https://gitlab.com/group/sub/repo" },
    { "git://example.org/a/b.git", "https://example.org/a/b" },
    { "https://gitea.lan/owner/repo/", "https://gitea.lan/owner/repo" },
  }
  for _, c in ipairs(cases) do
    it("rewrites " .. c[1], function()
      eq(c[2], remote.to_url(c[1]))
    end)
  end

  it("keeps the scheme and port of an http remote", function()
    eq("http://gitea.lan:3030/me/repo", remote.to_url "http://gitea.lan:3030/me/repo.git")
    eq("https://git.example.com:8443/me/repo", remote.to_url "https://git.example.com:8443/me/repo.git")
  end)

  it("drops the ssh port, which is not the web port", function()
    eq("https://git.example.com/me/repo", remote.to_url "ssh://git@git.example.com:2222/me/repo.git")
  end)

  it("maps an ssh host alias to the real host", function()
    local function resolve(host)
      return host == "github-work" and "github.com" or host
    end
    eq("https://github.com/org/repo", remote.to_url("git@github-work:org/repo.git", resolve))
    eq("https://github.com/org/repo", remote.to_url("ssh://git@github-work/org/repo.git", resolve))
  end)

  it("does not alias-resolve an http host", function()
    local seen = false
    remote.to_url("https://github-work/org/repo", function(h)
      seen = true
      return h
    end)
    eq(false, seen)
  end)

  it("returns nil for local paths", function()
    eq(nil, remote.to_url "/home/me/repo")
    eq(nil, remote.to_url "../repo")
    eq(nil, remote.to_url "file:///srv/git/repo.git")
    eq(nil, remote.to_url "")
  end)
end)
