--- A file list shown as a directory tree. Pure: no git, no windows.
local M = {}

--- @param files { path: string, status: string }[]
--- @param collapsed table<string, boolean> directory paths that are folded
--- @return { kind: "dir"|"file", path: string, name: string, depth: integer, folded?: boolean, file?: table }[]
function M.build(files, collapsed)
  local sorted = vim.deepcopy(files)
  table.sort(sorted, function(a, b)
    return a.path < b.path
  end)
  local out, seen = {}, {}
  for _, f in ipairs(sorted) do
    local parts = vim.split(f.path, "/", { plain = true })
    local hidden, prefix = false, nil
    for i = 1, #parts - 1 do
      prefix = prefix and (prefix .. "/" .. parts[i]) or parts[i]
      if not hidden and not seen[prefix] then
        seen[prefix] = true
        out[#out + 1] =
          { kind = "dir", path = prefix, name = parts[i], depth = i - 1, folded = collapsed[prefix] or false }
      end
      if collapsed[prefix] then
        hidden = true
      end
    end
    if not hidden then
      out[#out + 1] = { kind = "file", path = f.path, name = parts[#parts], depth = #parts - 1, file = f }
    end
  end
  return out
end

--- Every directory that holds a file.
--- @param files { path: string }[]
--- @return string[]
function M.dirs(files)
  local set, list = {}, {}
  for _, f in ipairs(files) do
    local prefix
    local parts = vim.split(f.path, "/", { plain = true })
    for i = 1, #parts - 1 do
      prefix = prefix and (prefix .. "/" .. parts[i]) or parts[i]
      if not set[prefix] then
        set[prefix] = true
        list[#list + 1] = prefix
      end
    end
  end
  table.sort(list)
  return list
end

--- The files under a directory, by exact path-prefix match.
function M.under(files, dir)
  local out = {}
  for _, f in ipairs(files) do
    if f.path:sub(1, #dir + 1) == dir .. "/" then
      out[#out + 1] = f
    end
  end
  return out
end

return M
