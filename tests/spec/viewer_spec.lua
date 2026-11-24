local testdeps = require "testdeps"
local viewer = require "git-gud.viewer"
local web = require "git-gud.web"

local function with_stub(fn)
  local saved = package.loaded["lazydiff"]
  local stub, calls = testdeps.stub_lazydiff()
  package.loaded["lazydiff"] = stub
  viewer.reset()
  local ok_, err = pcall(fn, calls, stub)
  package.loaded["lazydiff"] = saved
  viewer.reset()
  assert(ok_, err)
end

describe("viewer.parse_target", function()
  it("splits two-dot and three-dot ranges", function()
    eq({ "a", "b" }, { viewer.parse_target "a..b" })
    eq({ "main", "HEAD" }, { viewer.parse_target "main...HEAD" })
  end)

  it("treats one revision as against the working tree", function()
    eq({ "abc123", nil }, { viewer.parse_target "abc123" })
    eq({ "HEAD~2", nil }, { viewer.parse_target "HEAD~2" })
  end)

  it("does not split on a dangling dot pair", function()
    eq({ "a..", nil }, { viewer.parse_target "a.." })
  end)
end)

describe("viewer -> lazydiff", function()
  it("toggles the uncommitted diff and remembers it", function()
    with_stub(function(calls)
      viewer.toggle_worktree "/repo"
      eq("toggle", calls[1].name)
      eq({ mode = "diff", target = "HEAD", cwd = "/repo" }, calls[1].args[1])
      eq({ cwd = "/repo", kind = "range", from = "HEAD" }, viewer.last())
    end)
  end)

  it("does not remember a diff that the toggle closed", function()
    with_stub(function(_, stub)
      viewer.toggle_worktree "/repo"
      viewer.reset()
      viewer.toggle_worktree "/repo"
      eq(false, stub.is_open())
      eq(nil, viewer.last())
    end)
  end)

  it("passes a range as the diff target and records both ends", function()
    with_stub(function(calls)
      viewer.range("/repo", "abc..def")
      eq({ "diff", { "abc..def", nil, "/repo" } }, { calls[1].name, calls[1].args })
      eq({ cwd = "/repo", kind = "range", from = "abc", to = "def" }, viewer.last())
    end)
  end)

  it("shows one commit with show()", function()
    with_stub(function(calls)
      viewer.commit("/repo", "abc1234")
      eq("show", calls[1].name)
      eq({ "abc1234", "/repo" }, calls[1].args)
      -- /repo is not a repo, so the revision stays as given.
      eq({ cwd = "/repo", kind = "commit", rev = "abc1234" }, viewer.last())
    end)
  end)

  it("returns a copy of the last diff", function()
    with_stub(function()
      viewer.range("/repo", "a..b")
      local copy = viewer.last()
      copy.from = "changed"
      eq("a", viewer.last().from)
    end)
  end)
end)

describe("web.target", function()
  local head = "1111111111111111111111111111111111111111"

  it("opens a commit page for a shown commit", function()
    eq({ kind = "commit", rev = "abc" }, (web.target({ kind = "commit", rev = "abc", cwd = "/r" }, head)))
  end)

  it("compares both ends of a range", function()
    eq(
      { kind = "compare", from = "a", to = "b" },
      (web.target({ kind = "range", from = "a", to = "b", cwd = "/r" }, head))
    )
  end)

  it("refuses a diff that is only uncommitted work", function()
    local target, err = web.target({ kind = "range", from = "HEAD", cwd = "/r" }, head)
    eq(nil, target)
    ok(err:find "only uncommitted", err)
    target = web.target({ kind = "range", from = head, cwd = "/r" }, head)
    eq(nil, target)
  end)

  it("uses HEAD as the right side when a commit is compared with the working tree", function()
    local target = web.target({ kind = "range", from = "abcdef123456", cwd = "/r" }, head)
    eq("compare", target.kind)
    eq("HEAD", target.to)
    ok(target.note:find "commits only", target.note)
    ok(target.note:find "abcdef1", target.note)
  end)
end)
