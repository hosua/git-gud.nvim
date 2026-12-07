-- `V` range marks on Home's Status files (core feature range_marks): stage, unstage and
-- discard act on every marked file; discard names each one and defaults to No.
local repo = require "gitrepo"
local D = require "homedriver"
local git = repo.git
local RANGE = { range_marks = true, multi = true }

local function fixture()
  local d = repo.init(tmpdir())
  for _, n in ipairs { "a.txt", "b.txt" } do
    repo.write(d .. "/" .. n, "one\n")
  end
  git(d, "add", "-A")
  git(d, "commit", "-q", "-m", "two files")
  repo.write(d .. "/a.txt", "mine a\n")
  repo.write(d .. "/b.txt", "mine b\n")
  repo.write(d .. "/c.txt", "new c\n")
  return d
end

--- The row ids Home gave these files, in the order asked.
local function ids(rec, group, names)
  local out = {}
  for _, section in ipairs(rec.tab("status").sections) do
    if section.id == group then
      for _, r in ipairs(section.rows) do
        if vim.tbl_contains(names, r.label) then
          out[#out + 1] = r.id
        end
      end
    end
  end
  return out
end

local function marked(rec, tab_action, group, names)
  local picked = ids(rec, group, names)
  eq(#names, #picked, "rows not found for " .. vim.inspect(names))
  local body = rec.tab "status"
  local row
  for _, section in ipairs(body.sections) do
    for _, r in ipairs(section.rows) do
      if r.id == picked[1] then
        row = r
      end
    end
  end
  rec.dialog = nil
  body.on_action(tab_action, { row = row, marked = picked, handle = rec.handle })
end

describe("Home Status: V range marks", function()
  it("turns multi on only when the core has range_marks", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      eq(true, rec.tab("status").multi)
      eq(nil, rec.tab("log").multi, "only Status acts on a range of files")
    end, RANGE)
    D.with_driver(d, function(rec)
      eq(nil, rec.tab("status").multi)
    end)
  end)

  it("stages every marked file, and only those", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      marked(rec, "home.stage", "unstaged", { "a.txt", "b.txt" })
      eq("a.txt\nb.txt", git(d, "diff", "--cached", "--name-only"))
      ok(#rec.toasts > 0)
    end, RANGE)
  end)

  it("unstages every marked file", function()
    local d = fixture()
    git(d, "add", "-A")
    D.with_driver(d, function(rec)
      marked(rec, "home.unstage", "staged", { "a.txt", "c.txt" })
      eq("b.txt", git(d, "diff", "--cached", "--name-only"))
    end, RANGE)
  end)

  it("skips marked files the action does not apply to", function()
    local d = fixture()
    git(d, "add", "a.txt")
    D.with_driver(d, function(rec)
      local row = rec.tab("status").sections[1].rows[1]
      local both = vim.list_extend(ids(rec, "staged", { "a.txt" }), ids(rec, "unstaged", { "b.txt" }))
      rec.tab("status").on_action("home.stage", { row = row, marked = both, handle = rec.handle })
      eq("a.txt\nb.txt", git(d, "diff", "--cached", "--name-only"))
    end, RANGE)
  end)

  it("discard names every marked file, defaults to No and changes nothing until Yes", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      marked(rec, "home.discard", "unstaged", { "a.txt", "b.txt" })
      local dialog = rec.dialog
      ok(dialog and dialog.danger, "no danger confirm")
      local text = table.concat(dialog.lines, "\n")
      ok(text:find("a.txt", 1, true) and text:find("b.txt", 1, true), text)
      ok(not text:find("c.txt", 1, true), "c.txt was not marked:\n" .. text)
      eq({ key = "n", label = "cancel", default = true }, dialog.choices[2])
      dialog.on_choice "n"
      eq({ "mine a" }, vim.fn.readfile(d .. "/a.txt"))
      marked(rec, "home.discard", "unstaged", { "a.txt", "b.txt" })
      rec.dialog.on_choice "y"
      eq({ "one" }, vim.fn.readfile(d .. "/a.txt"))
      eq({ "one" }, vim.fn.readfile(d .. "/b.txt"))
      ok(vim.uv.fs_stat(d .. "/c.txt"), "an unmarked file was touched")
    end, RANGE)
  end)

  it("discard refuses a file that changed after the confirm, keeps the rest", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      rec.notices = rec.notices
      marked(rec, "home.discard", "unstaged", { "a.txt", "b.txt" })
      repo.write(d .. "/a.txt", "edited meanwhile\n")
      rec.dialog.on_choice "y"
      vim.wait(300)
      eq({ "edited meanwhile" }, vim.fn.readfile(d .. "/a.txt"))
      eq({ "one" }, vim.fn.readfile(d .. "/b.txt"))
      ok(#rec.notices > 0, "the refused file was not reported")
    end, RANGE)
  end)

  it("without marks the keys act on the cursor row as before", function()
    local d = fixture()
    D.with_driver(d, function(rec)
      rec.key("status", "stage", { group = "unstaged", name = "a.txt" })
      eq("a.txt", git(d, "diff", "--cached", "--name-only"))
    end, RANGE)
  end)
end)
