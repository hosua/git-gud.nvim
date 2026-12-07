-- Tester-written adversarial checks for Home's V range marks (wave G). Each case builds a
-- repo with awkward files, copies it, runs the range action through the Home tab on one
-- copy and the equivalent plain git commands on the other, then compares the full state
-- (status v2, refs, index, stash, worktree bytes, markers).
--   nvim --headless -u NONE -l tests/run.lua adversarial tester_range_g
local repo = require "gitrepo"
local S = require "repostate"
local D = require "homedriver"
local git, write = repo.git, repo.write
local RANGE = { range_marks = true, multi = true }

local function build()
  local d = repo.init(tmpdir())
  write(d .. "/p.txt", "p1\np2\np3\n")
  write(d .. "/old.txt", "rename me\nline\nline2\nline3\n")
  write(d .. "/sub/dir/deep.txt", "deep\n")
  local f = io.open(d .. "/bin.dat", "wb")
  f:write "\0\1\2\3\255"
  f:close()
  git(d, "add", "-A")
  git(d, "commit", "-q", "-m", "base")
  -- partially staged: staged edit, then another unstaged edit
  write(d .. "/p.txt", "p1 staged\np2\np3\n")
  git(d, "add", "p.txt")
  write(d .. "/p.txt", "p1 staged\np2\np3 worktree\n")
  -- staged rename with a further worktree edit
  git(d, "mv", "old.txt", "new.txt")
  write(d .. "/new.txt", "rename me\nline\nline2\nline3 edited\n")
  -- binary modified, nested modified, untracked nested and top
  f = io.open(d .. "/bin.dat", "wb")
  f:write "\0\9\9\9\255\254"
  f:close()
  write(d .. "/sub/dir/deep.txt", "deep changed\n")
  write(d .. "/sub/dir/new-untracked.txt", "u deep\n")
  write(d .. "/top-untracked.txt", "u top\n")
  return d
end

local function copy(d)
  local c = tmpdir()
  vim.fn.delete(c, "rf")
  vim.system({ "cp", "-a", d, c }):wait()
  return c
end

local function find(rec, group, name)
  for _, section in ipairs(rec.tab("status").sections) do
    if section.id == group then
      for _, r in ipairs(section.rows) do
        if r.data.name == name then
          return r
        end
      end
    end
  end
end

--- picks = { {group, name}, ... }
local function marked(rec, action, picks)
  local ids, first = {}, nil
  for _, p in ipairs(picks) do
    local r = find(rec, p[1], p[2])
    ok(r, ("no row %s/%s"):format(p[1], p[2]))
    first = first or r
    ids[#ids + 1] = r.id
  end
  rec.dialog = nil
  rec.tab("status").on_action(action, { row = first, marked = ids, handle = rec.handle })
end

local function same(a, b, msg)
  local sa, sb = S.state(a), S.state(b)
  eq(sb.status, sa.status, msg .. ": status")
  eq(sb.index, sa.index, msg .. ": index")
  eq(sb.files, sa.files, msg .. ": worktree bytes")
  eq(sb.refs, sa.refs, msg .. ": refs")
  eq(sb.head, sa.head, msg .. ": head")
  eq(sb.stash, sa.stash, msg .. ": stash")
  eq(sb.markers, sa.markers, msg .. ": markers")
end

local UNSTAGED = {
  { "unstaged", "p.txt" },
  { "unstaged", "bin.dat" },
  { "unstaged", "sub/dir/deep.txt" },
  { "untracked", "sub/dir/new-untracked.txt" },
}

describe("range marks (tester, wave G)", function()
  it("stage over partial/binary/subdir/untracked equals plain git add", function()
    local d = build()
    local ref = copy(d)
    git(ref, "add", "--", "p.txt", "bin.dat", "sub/dir/deep.txt", "sub/dir/new-untracked.txt")
    D.with_driver(d, function(rec)
      marked(rec, "home.stage", UNSTAGED)
    end, RANGE)
    same(d, ref, "stage")
  end)

  it("unstage of a partially staged file and a rename equals plain restore --staged", function()
    local d = build()
    local ref = copy(d)
    local st = git(ref, "status", "--porcelain")
    git(ref, "restore", "--staged", "--", "p.txt")
    git(ref, "restore", "--staged", "--", "new.txt")
    git(ref, "restore", "--staged", "--", "old.txt")
    D.with_driver(d, function(rec)
      local picks = {}
      for _, s in ipairs(rec.tab("status").sections) do
        if s.id == "staged" then
          for _, r in ipairs(s.rows) do
            picks[#picks + 1] = { "staged", r.data.name }
          end
        end
      end
      ok(#picks >= 2, "staged rows: " .. st)
      marked(rec, "home.unstage", picks)
    end, RANGE)
    same(d, ref, "unstage")
  end)

  it("a range that crosses section headers: stage skips the staged row, discard skips it too", function()
    local d = build()
    local ref = copy(d)
    git(ref, "add", "--", "p.txt", "top-untracked.txt")
    D.with_driver(d, function(rec)
      marked(rec, "home.stage", {
        { "staged", "p.txt" },
        { "unstaged", "p.txt" },
        { "untracked", "top-untracked.txt" },
      })
    end, RANGE)
    same(d, ref, "cross-section stage")

    local d2 = build()
    local ref2 = copy(d2)
    git(ref2, "restore", "--worktree", "--", "p.txt")
    vim.fn.delete(ref2 .. "/top-untracked.txt")
    D.with_driver(d2, function(rec)
      marked(rec, "home.discard", {
        { "staged", "p.txt" },
        { "unstaged", "p.txt" },
        { "untracked", "top-untracked.txt" },
      })
      local text = table.concat(rec.dialog.lines, "\n")
      ok(text:find("top-untracked.txt", 1, true) and text:find("deleted", 1, true), text)
      ok(text:find("p.txt", 1, true) and text:find("reset", 1, true), text)
      ok(not text:find("deep.txt", 1, true), text)
      rec.dialog.on_choice "y"
    end, RANGE)
    same(d2, ref2, "cross-section discard (staged edit must survive)")
  end)

  it("discard: dialog names every file, No is the default, N changes nothing at all", function()
    local d = build()
    local before = S.state(d)
    D.with_driver(d, function(rec)
      marked(rec, "home.discard", UNSTAGED)
      local text = table.concat(rec.dialog.lines, "\n")
      for _, p in ipairs(UNSTAGED) do
        ok(text:find(p[2], 1, true), "dialog misses " .. p[2] .. ":\n" .. text)
      end
      ok(text:find("new-untracked.txt (deleted)", 1, true), text)
      ok(text:find("p.txt (reset)", 1, true), text)
      ok(rec.dialog.danger)
      for _, c in ipairs(rec.dialog.choices) do
        eq(c.key == "n", c.default == true, "default must be only No")
      end
      rec.dialog.on_choice "n"
    end, RANGE)
    eq(before, S.state(d), "No changed state")
    D.with_driver(d, function(rec)
      marked(rec, "home.discard", UNSTAGED)
      rec.dialog.on_choice "x"
      rec.dialog.on_choice(nil)
    end, RANGE)
    eq(before, S.state(d), "unknown/nil choice changed state")
  end)

  it("discard Yes equals plain restore + clean and keeps the staged side", function()
    local d = build()
    local ref = copy(d)
    git(ref, "restore", "--worktree", "--", "p.txt", "bin.dat", "sub/dir/deep.txt")
    git(ref, "clean", "-fq", "--", "sub/dir/new-untracked.txt")
    D.with_driver(d, function(rec)
      marked(rec, "home.discard", UNSTAGED)
      rec.dialog.on_choice "y"
    end, RANGE)
    same(d, ref, "discard")
  end)

  it("a file edited, deleted or swapped after the confirm is refused, the others go through", function()
    for _, mut in ipairs {
      function(d)
        write(d .. "/p.txt", "edited meanwhile\n")
      end,
      function(d)
        vim.fn.delete(d .. "/p.txt")
      end,
      function(d)
        write(d .. "/sub/dir/new-untracked.txt", "u deep\n!")
      end,
      function(d)
        write(d .. "/sub/dir/new-untracked.txt", "X deep\n")
      end, -- same size
    } do
      local d = build()
      local ref = copy(d)
      local victim
      D.with_driver(d, function(rec)
        marked(rec, "home.discard", UNSTAGED)
        mut(d)
        victim = S.state(d).files
        rec.dialog.on_choice "y"
        vim.wait(300)
        ok(#rec.notices > 0, "refusal not reported")
        ok(
          rec.notices[1].msg:find("changed after", 1, true) or rec.notices[1].msg:find("of 4", 1, true),
          rec.notices[1].msg
        )
      end, RANGE)
      local after = S.state(d).files
      -- the mutated file keeps the mutated bytes; every unmutated marked file is discarded
      local reset = copy(ref)
      local touched = {}
      for k, v in pairs(victim) do
        if after[k] == v then
          touched[#touched + 1] = k
        end
      end
      ok(#touched >= 1, "nothing kept")
      ok(after["bin.dat"] ~= victim["bin.dat"], "bin.dat was not discarded after a sibling failed")
      ok(after["sub/dir/deep.txt"] ~= victim["sub/dir/deep.txt"], "deep.txt was not discarded after a sibling failed")
      eq(S.state(d).stash, S.state(ref).stash)
      eq(S.state(d).refs, S.state(ref).refs)
      vim.fn.delete(reset, "rf")
    end
  end)

  it("a marked range with only unusable files tells the user and changes nothing", function()
    local d = build()
    local before = S.state(d)
    D.with_driver(d, function(rec)
      marked(rec, "home.stage", { { "staged", "p.txt" } })
      ok(#rec.notices > 0, "silent no-op")
      marked(rec, "home.unstage", { { "unstaged", "p.txt" } })
      marked(rec, "home.discard", { { "staged", "p.txt" } })
      ok(rec.dialog == nil, "discard confirm opened for nothing")
    end, RANGE)
    eq(before, S.state(d))
  end)

  it("without range_marks the keys keep acting on the cursor row only", function()
    local d = build()
    local ref = copy(d)
    git(ref, "add", "--", "bin.dat")
    D.with_driver(d, function(rec)
      rec.key("status", "stage", { group = "unstaged", name = "bin.dat" })
    end)
    same(d, ref, "no range marks")
  end)
end)
