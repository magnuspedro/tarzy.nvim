-- GitHub access for tarzy: REST API requests and tarball downloads, done with curl.
local Config = require("lazy.core.config")
local Process = require("lazy.manage.process")
local Util = require("lazy.util")

local M = {}

---@class TarzyResponse
---@field status number
---@field headers table<string, string>
---@field body string
---@field json? any

--- Returns `owner/repo` for a GitHub url, or nil when the url is not a GitHub repository.
---@param url? string
---@return string?
function M.repo(url)
  if not url then
    return
  end
  local host = M.host()
  local path = url:match("^https?://" .. vim.pesc(host) .. "/(.*)$")
    or url:match("^git@" .. vim.pesc(host) .. ":(.*)$")
    or url:match("^ssh://git@" .. vim.pesc(host) .. "/(.*)$")
  if not path then
    return
  end
  path = path:gsub("/+$", ""):gsub("%.git$", "")
  local owner, name = path:match("^([^/]+)/([^/]+)$")
  if owner then
    return owner .. "/" .. name
  end
end

function M.host()
  return Config.options.github.host
end

---@return string?
function M.token()
  local token = Config.options.github.token
  if type(token) == "function" then
    token = token()
  end
  token = token or vim.env.GITHUB_TOKEN or vim.env.GH_TOKEN
  if type(token) == "string" and token ~= "" then
    return vim.trim(token)
  end
end

--- Writes the auth header to a private temp file, so the token is never part of a command line.
---@param args string[]
---@return string? file to delete afterwards
local function auth(args)
  local token = M.token()
  if not token then
    return
  end
  local file = vim.fn.tempname()
  local fd = assert(vim.uv.fs_open(file, "w", tonumber("600", 8)))
  vim.uv.fs_write(fd, "Authorization: Bearer " .. token .. "\n")
  vim.uv.fs_close(fd)
  vim.list_extend(args, { "-H", "@" .. file })
  return file
end

---@param file string
local function read(file)
  local ok, data = pcall(Util.read_file, file)
  return ok and data or ""
end

---@param raw string
local function parse_headers(raw)
  ---@type table<string, string>
  local headers = {}
  local status = 0
  -- with redirects, curl writes one header block per response: keep the last one
  for _, line in ipairs(vim.split(raw:gsub("\r", ""), "\n")) do
    local code = line:match("^HTTP/%S+%s+(%d+)")
    if code then
      status = tonumber(code) --[[@as number]]
      headers = {}
    else
      local k, v = line:match("^([^:]+):%s*(.*)$")
      if k then
        headers[k:lower()] = v
      end
    end
  end
  return status, headers
end

---@param res TarzyResponse
---@param what string
local function api_error(res, what)
  local msg = res.json and type(res.json) == "table" and res.json.message or vim.trim(res.body)
  if res.headers["x-ratelimit-remaining"] == "0" then
    local reset = tonumber(res.headers["x-ratelimit-reset"])
    return ("GitHub API rate limit reached while fetching %s.%s%s"):format(
      what,
      reset and (" It resets at " .. os.date("%H:%M", reset) .. ".") or "",
      M.token() and "" or " Set `GITHUB_TOKEN` to raise the limit."
    )
  end
  if res.status == 404 then
    return ("GitHub: %s not found.%s"):format(
      what,
      M.token() and "" or " If the repository is private, set `GITHUB_TOKEN`."
    )
  end
  return ("GitHub API error %s while fetching %s: %s"):format(res.status, what, msg or "")
end

--- Request a GitHub REST API path, e.g. `/repos/folke/lazy.nvim`.
--- Returns the response, or nil and an error message.
---@async
---@param path string
---@param opts? {etag?:string, accept?:string, what?:string}
---@return TarzyResponse?, string?
function M.api(path, opts)
  opts = opts or {}
  local body_file = vim.fn.tempname()
  local url = Config.options.github.api .. path
  local args = {
    "-sS",
    "-L",
    "-D",
    "-",
    "-o",
    body_file,
    "-H",
    "Accept: " .. (opts.accept or "application/vnd.github+json"),
    "-H",
    "X-GitHub-Api-Version: 2022-11-28",
    "-A",
    "tarzy.nvim",
  }
  if opts.etag then
    vim.list_extend(args, { "-H", "If-None-Match: " .. opts.etag })
  end
  local auth_file = auth(args)
  args[#args + 1] = url

  local lines, code = Process.exec({ "curl", unpack(args) }, { timeout = Config.options.git.timeout * 1000 })
  if auth_file then
    vim.uv.fs_unlink(auth_file)
  end
  local body = read(body_file)
  vim.uv.fs_unlink(body_file)

  local what = opts.what or path
  if code ~= 0 then
    return nil, ("Failed to fetch %s: %s"):format(what, vim.trim(table.concat(lines, "\n")))
  end

  local status, headers = parse_headers(table.concat(lines, "\n"))
  ---@type TarzyResponse
  local res = { status = status, headers = headers, body = body }
  if body ~= "" and (headers["content-type"] or ""):find("json") then
    local ok, json = pcall(vim.json.decode, body, { luanil = { object = true, array = true } })
    res.json = ok and json or nil
  end
  if status == 304 or (status >= 200 and status < 300) then
    return res
  end
  return nil, api_error(res, what)
end

--- Request all pages of a list endpoint (follows the `Link: rel="next"` header).
---@async
---@param path string
---@param opts? {etag?:string, what?:string, max_pages?:number}
---@return {items:any[], etag?:string, not_modified?:boolean}?, string?
function M.api_list(path, opts)
  opts = opts or {}
  local items = {}
  local res, err = M.api(path, { etag = opts.etag, what = opts.what })
  if not res then
    return nil, err
  end
  if res.status == 304 then
    return { items = {}, etag = opts.etag, not_modified = true }
  end
  local etag = res.headers.etag
  local pages = 1
  while res do
    vim.list_extend(items, res.json or {})
    local next_url = (res.headers.link or ""):match('<([^>]+)>%s*;%s*rel="next"')
    if not next_url or pages >= (opts.max_pages or 10) then
      break
    end
    pages = pages + 1
    res, err = M.api(next_url:sub(#Config.options.github.api + 1), { what = opts.what })
    if not res then
      return nil, err
    end
  end
  return { items = items, etag = etag }
end

--- URL of the tarball of `repo` at `ref` (a branch, tag or commit).
---@param repo string
---@param ref string
function M.tarball_url(repo, ref)
  if M.token() then
    -- the API endpoint works for private repositories as well
    return Config.options.github.api .. "/repos/" .. repo .. "/tarball/" .. ref
  end
  return Config.options.github.archive:format(repo, ref)
end

--- Download the tarball of `repo` at `ref` to `file`.
---@async
---@param repo string
---@param ref string
---@param file string
---@return boolean ok, string? err
function M.download(repo, ref, file)
  local args = { "-fsSL", "--retry", "2", "-A", "tarzy.nvim", "-o", file }
  local auth_file = auth(args)
  args[#args + 1] = M.tarball_url(repo, ref)
  local lines, code = Process.exec({ "curl", unpack(args) }, { timeout = Config.options.git.timeout * 1000 })
  if auth_file then
    vim.uv.fs_unlink(auth_file)
  end
  if code ~= 0 then
    local msg = vim.trim(table.concat(lines, "\n"))
    if msg:find("404") then
      msg = msg .. "\n" .. repo .. "@" .. ref .. " was not found."
      if not M.token() then
        msg = msg .. " If the repository is private, set `GITHUB_TOKEN`."
      end
    end
    return false, msg
  end
  return true
end

--- GitHub tarballs are made with `git archive`, which stores the commit id
--- in the pax global header at the start of the archive.
---@param file string path to a .tar.gz
---@return string?
function M.tarball_commit(file)
  local fd = io.open(file, "rb")
  if not fd then
    return
  end
  -- the header is in the first few hundred bytes of compressed data
  local data = fd:read(64 * 1024)
  fd:close()
  local ok, tar = pcall(require("lazy.manage.inflate").gunzip, data or "", 1024)
  if not ok or #tar < 1024 or tar:sub(157, 157) ~= "g" then
    return
  end
  return tar:sub(513, 1024):match("comment=(%x+)\n")
end

--- Formats an ISO 8601 date the same way as `git log --format=%cr`.
---@param iso string
function M.relative(iso)
  local y, mo, d, h, mi, s = (iso or ""):match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
  if not y then
    return iso or ""
  end
  local utc = os.time({
    year = tonumber(y) --[[@as integer]],
    month = tonumber(mo) --[[@as integer]],
    day = tonumber(d) --[[@as integer]],
    hour = tonumber(h),
    min = tonumber(mi),
    sec = tonumber(s),
    isdst = false,
  })
  -- os.time interprets the table as local time: correct for the local UTC offset
  local now = os.time()
  local offset = os.difftime(now, os.time(os.date("!*t", now) --[[@as osdateparam]]))
  local delta = math.max(0, now - (utc + offset))
  local units = {
    { 365 * 24 * 3600, "year" },
    { 30 * 24 * 3600, "month" },
    { 7 * 24 * 3600, "week" },
    { 24 * 3600, "day" },
    { 3600, "hour" },
    { 60, "minute" },
    { 1, "second" },
  }
  for _, unit in ipairs(units) do
    local n = math.floor(delta / unit[1])
    if n >= 1 then
      return ("%d %s%s ago"):format(n, unit[2], n == 1 and "" or "s")
    end
  end
  return "now"
end

return M
