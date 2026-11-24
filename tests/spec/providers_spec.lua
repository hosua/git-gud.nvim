local providers = require "git-gud.link.providers"

local SHA = "abc1234"

describe("providers.detect", function()
  local cases = {
    { "https://github.com/o/r", "github" },
    { "https://gitlab.com/o/r", "gitlab" },
    { "https://bitbucket.org/o/r", "bitbucket" },
    { "https://codeberg.org/o/r", "gitea" },
    { "https://git.sr.ht/~o/r", "sourcehut" },
    { "https://gitlab.company.io/o/r", "gitlab" },
    { "https://gitea.lan:3030/o/r", "gitea" },
    { "https://forgejo.example/o/r", "gitea" },
    { "https://git.unknown.example/o/r", "gitea" },
  }
  for _, c in ipairs(cases) do
    it(c[1] .. " is " .. c[2], function()
      eq(c[2], (providers.detect(c[1])))
    end)
  end

  it("lets the pinned name win, case-insensitively", function()
    eq("gitlab", (providers.detect("https://github.com/o/r", "GitLab")))
  end)

  it("ignores a pin it does not know", function()
    eq("github", (providers.detect("https://github.com/o/r", "svn")))
  end)
end)

describe("provider urls", function()
  local repo = "https://host.example/o/r"

  it("github", function()
    local p = providers.PROVIDERS.github
    eq(repo .. "/commit/" .. SHA, p.commit(repo, SHA))
    eq(repo .. "/compare/a...b", p.compare(repo, "a", "b"))
  end)

  it("gitlab", function()
    local p = providers.PROVIDERS.gitlab
    eq(repo .. "/-/commit/" .. SHA, p.commit(repo, SHA))
    eq(repo .. "/-/compare/a...b", p.compare(repo, "a", "b"))
  end)

  it("bitbucket joins the compare ends with CR, newest first", function()
    local p = providers.PROVIDERS.bitbucket
    eq(repo .. "/commits/" .. SHA, p.commit(repo, SHA))
    eq(repo .. "/branches/compare/b%0Da", p.compare(repo, "a", "b"))
  end)

  it("gitea uses the github paths without file anchors", function()
    local p = providers.PROVIDERS.gitea
    eq(repo .. "/commit/" .. SHA, p.commit(repo, SHA))
    eq(repo .. "/compare/a...b", p.compare(repo, "a", "b"))
    eq(nil, p.anchor)
  end)

  it("sourcehut has a commit page and no compare page", function()
    local p = providers.PROVIDERS.sourcehut
    eq(repo .. "/commit/" .. SHA, p.commit(repo, SHA))
    eq(nil, p.compare)
  end)

  it("anchors a file on github only", function()
    eq("#diff-" .. vim.fn.sha256 "lua/x.lua", providers.file_anchor(providers.PROVIDERS.github, "lua/x.lua"))
    eq("", providers.file_anchor(providers.PROVIDERS.gitlab, "lua/x.lua"))
    eq("", providers.file_anchor(providers.PROVIDERS.github, nil))
    eq("", providers.file_anchor(providers.PROVIDERS.github, ""))
  end)
end)
