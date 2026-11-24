local menu = require "git-gud.menu"

describe("menu.status_lines", function()
  local a = { hash = "aaa1111", index = 4 }
  local b = { hash = "bbb2222", index = 2 }

  it("explains Enter with nothing marked", function()
    ok(menu.status_lines({})[1]:find "Enter runs the row", "no marks")
  end)

  it("names the compare step with one mark", function()
    ok(menu.status_lines({ a })[1]:find "aaa1111 marked", "one mark")
  end)

  it("shows the exact range command with two marks", function()
    ok(menu.status_lines({ a, b })[1]:find("git diff aaa1111..bbb2222", 1, true), "two marks")
  end)
end)
