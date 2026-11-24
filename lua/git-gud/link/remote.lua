--- Remote URL parsing, pure: turn whatever `git remote get-url` prints into the
--- repo's https page.
local M = {}

--- Turn a remote URL into the repo's web page. Handles scp-style
--- `git@host:owner/repo.git`, `ssh://user@host:port/path`, `git://` and
--- `http(s)://`. Any user and password are dropped. An http(s) remote keeps its
--- scheme and port (a Gitea on :3030 serves its pages there). An ssh or git
--- remote becomes https on the default port, since the ssh port is not the web
--- port. `resolve_host` maps an ssh Host alias to the real hostname. Returns nil
--- for local paths.
--- @param remote string
--- @param resolve_host? fun(host: string): string
--- @return string|nil
function M.to_url(remote, resolve_host)
  remote = vim.trim(remote)
  local host, path
  local web_scheme = "https"
  local scheme, rest = remote:match "^(%a[%w+.-]*)://(.+)$"
  if scheme then
    if scheme == "file" then
      return nil
    end
    host, path = rest:match "^([^/]+)/(.+)$"
    if host then
      host = host:gsub("^.*@", "")
      if scheme == "http" or scheme == "https" then
        web_scheme = scheme
      else
        host = host:gsub(":%d*$", "")
      end
    end
    if host and scheme:match "ssh" and resolve_host then
      host = resolve_host(host)
    end
  else
    -- scp-like syntax. A colon after a slash means a local path, not a host.
    host, path = remote:match "^([^/:]+):(.+)$"
    if host then
      host = host:gsub("^.*@", "")
      if resolve_host then
        host = resolve_host(host)
      end
    end
  end
  if not host or host == "" or not path then
    return nil
  end
  path = path:gsub("^/+", ""):gsub("/+$", ""):gsub("%.git$", "")
  return ("%s://%s/%s"):format(web_scheme, host, path)
end

return M
