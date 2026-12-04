local diff = require "git-gud.diff"

describe("OpenTUI diff bridge", function()
  it("rejects dash targets even on the fallback path", function()
    local success, err = diff.open { mode = "show", target = "--help" }
    eq(false, success)
    ok(err:find "target")
  end)

  it("forwards the complete spec when the binary is missing", function()
    local saved, ld = package.loaded.opentui, package.loaded.lazydiff
    local received
    package.loaded.opentui = {
      bin = function()
        return "/no/such/binary"
      end,
    }
    package.loaded.lazydiff = {
      open = function(o)
        received = o
        return true
      end,
    }
    local opts = { mode = "patch", stdin = "patch text", cwd = "/repo" }
    local result = diff.open(opts)
    package.loaded.opentui, package.loaded.lazydiff = saved, ld
    eq(true, result)
    eq(opts, received)
  end)
end)
