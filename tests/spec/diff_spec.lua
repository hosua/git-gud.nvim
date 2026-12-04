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

describe("OpenTUI diff window title", function()
  it("reads the last title line the app wrote, danger only when it says so", function()
    eq({ title = "Confirm discard", danger = true }, diff.parse_title '{"title":"Confirm discard","danger":true}')
    eq({ title = "Git diff", danger = false }, diff.parse_title '{"title":"Git diff","danger":false}')
    eq({ title = "Git diff", danger = false }, diff.parse_title '{"title":"Git diff"}')
    eq({ title = "x", danger = false }, diff.parse_title '{"title":"x","danger":"yes"}')
  end)

  it("ignores half-written and foreign lines", function()
    eq(nil, diff.parse_title "")
    eq(nil, diff.parse_title(nil))
    eq(nil, diff.parse_title '{"title":"Conf')
    eq(nil, diff.parse_title "[1,2]")
    eq(nil, diff.parse_title '{"danger":true}')
  end)

  it("swaps only the FloatTitle entry of the window highlights", function()
    local base = "NormalFloat:PopupNormal,FloatTitle:OpenTUITitle,FloatBorder:PopupBorder"
    eq("NormalFloat:PopupNormal,FloatTitle:OpenTUITitleDanger,FloatBorder:PopupBorder", diff.title_winhl(base, true))
    eq(base, diff.title_winhl(diff.title_winhl(base, true), false))
    eq("NormalFloat:PopupNormal,FloatTitle:OpenTUITitleDanger", diff.title_winhl("NormalFloat:PopupNormal", true))
    eq("FloatTitle:OpenTUITitle", diff.title_winhl("", false))
  end)
end)
