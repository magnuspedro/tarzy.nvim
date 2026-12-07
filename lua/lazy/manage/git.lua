-- Version information for installed plugins.
--
-- Plugins are installed from tarballs, so there is no `.git` directory.
-- Instead, every plugin directory has a `.tarzy.json` file that records the
-- installed commit and what is known about the remote repository (default
-- branch, branch heads and tags). The remote information is refreshed by the
-- `git.fetch` task, so all functions in this module work offline.
local Config = require("lazy.core.config")
local Semver = require("lazy.manage.semver")
local Util = require("lazy.util")

local M = {}

M.META = ".tarzy.json"

---@alias GitInfo {branch?:string, commit?:string, tag?:string, version?:Semver}

---@class TarzyRemote
---@field default_branch? string
---@field branches table<string, string> branch name -> commit
---@field tags? table<string, string> tag name -> commit (nil until fetched)
---@field etags table<string, string>

---@class TarzyMeta
---@field url string
---@field repo string owner/name
---@field commit string
---@field branch? string
---@field tag? string
---@field remote TarzyRemote

---@type table<string, {mtime:number, size:number, meta:TarzyMeta}>
local cache = {}

---@param meta? table
---@return TarzyMeta?
local function normalize(meta)
  if type(meta) ~= "table" or type(meta.commit) ~= "string" then
    return
  end
  meta.remote = type(meta.remote) == "table" and meta.remote or {}
  meta.remote.branches = meta.remote.branches or {}
  meta.remote.etags = meta.remote.etags or {}
  return meta --[[@as TarzyMeta]]
end

--- Read the metadata of an installed plugin.
---@param dir string
---@return TarzyMeta?
function M.read(dir)
  local file = dir .. "/" .. M.META
  local stat = vim.uv.fs_stat(file)
  if not stat then
    cache[dir] = nil
    return
  end
  local c = cache[dir]
  if c and c.mtime == stat.mtime.sec + stat.mtime.nsec / 1e9 and c.size == stat.size then
    return vim.deepcopy(c.meta)
  end
  local ok, data = pcall(Util.read_file, file)
  if not ok then
    return
  end
  local decoded, json = pcall(vim.json.decode, data, { luanil = { object = true, array = true } })
  local meta = decoded and normalize(json) or nil
  if meta then
    cache[dir] = { mtime = stat.mtime.sec + stat.mtime.nsec / 1e9, size = stat.size, meta = vim.deepcopy(meta) }
  end
  return meta
end

---@param dir string
---@param meta TarzyMeta
function M.write(dir, meta)
  cache[dir] = nil
  local remote = vim.deepcopy(meta.remote or {})
  -- make sure empty tables are written as objects
  for _, k in ipairs({ "branches", "tags", "etags" }) do
    if remote[k] and vim.tbl_isempty(remote[k]) then
      remote[k] = vim.empty_dict()
    end
  end
  local data = vim.deepcopy(meta)
  data.remote = remote
  Util.write_file(dir .. "/" .. M.META, vim.json.encode(data))
end

---@param repo string plugin directory
---@param details? boolean kept for compatibility, details are always included
---@return GitInfo?
function M.info(repo, details)
  local meta = M.read(repo)
  if not meta then
    return
  end
  ---@type GitInfo
  local ret = { commit = meta.commit, branch = meta.branch }
  -- the installed tag, or a tag that points to the installed commit
  local tag = meta.tag
  if not tag and details ~= false then
    for name, commit in pairs(meta.remote.tags or {}) do
      if commit == meta.commit then
        tag = name
        if Semver.version(name) then
          break
        end
      end
    end
  end
  if tag then
    ret.tag = tag
    ret.version = Semver.version(tag)
  end
  return ret
end

---@param a GitInfo
---@param b GitInfo
function M.eq(a, b)
  local ra = a.commit and a.commit:sub(1, 7)
  local rb = b.commit and b.commit:sub(1, 7)
  return ra == rb
end

---@class TaggedSemver: Semver
---@field tag string

---@param spec? string
function M.get_versions(repo, spec)
  local range = Semver.range(spec or "*")
  ---@type TaggedSemver[]
  local versions = {}
  for _, tag in ipairs(M.get_tags(repo)) do
    local v = Semver.version(tag)
    ---@cast v TaggedSemver
    if v and range:matches(v) then
      v.tag = tag
      table.insert(versions, v)
    end
  end
  return versions
end

function M.get_tags(repo)
  local meta = M.read(repo)
  return meta and vim.tbl_keys(meta.remote.tags or {}) or {}
end

---@param plugin LazyPlugin
---@param meta? TarzyMeta
---@return string?
function M.get_branch(plugin, meta)
  if plugin.branch then
    return plugin.branch
  end
  meta = meta or M.read(plugin.dir)
  return meta and (meta.remote.default_branch or meta.branch)
end

-- Return the last commit for the given branch
---@param repo string
---@param branch string
---@param origin? boolean
function M.get_commit(repo, branch, origin)
  local meta = M.read(repo)
  if not meta then
    return
  end
  if origin and meta.remote.branches[branch] then
    return meta.remote.branches[branch]
  end
  if meta.branch == branch then
    return meta.commit
  end
end

--- Whether the target of the plugin is resolved from its tags.
---@param plugin LazyPlugin
function M.needs_tags(plugin)
  if plugin.commit then
    return false
  end
  return plugin.tag ~= nil or M.get_version(plugin) ~= nil
end

---@param plugin LazyPlugin
---@return string|boolean|nil
function M.get_version(plugin)
  local version = (plugin.version == nil and plugin.branch == nil) and Config.options.defaults.version
    or plugin.version
  return version or nil
end

---@param plugin LazyPlugin
---@param meta? TarzyMeta
---@return GitInfo?
function M.get_target(plugin, meta)
  meta = meta or M.read(plugin.dir)
  if not meta then
    return
  end

  local branch = assert(M.get_branch(plugin, meta), "unknown branch for " .. plugin.name)

  if plugin.commit then
    return {
      branch = branch,
      commit = plugin.commit,
    }
  end
  if plugin.tag then
    local commit = meta.remote.tags and meta.remote.tags[plugin.tag]
    if not commit and meta.tag == plugin.tag then
      commit = meta.commit
    end
    return {
      branch = branch,
      tag = plugin.tag,
      commit = commit,
    }
  end

  local version = M.get_version(plugin)
  if version then
    local versions = {}
    for tag, commit in pairs(meta.remote.tags or {}) do
      local v = Semver.version(tag)
      ---@cast v TaggedSemver
      if v and Semver.range(version == true and "*" or version --[[@as string]]):matches(v) then
        v.tag = tag
        v.commit = commit
        versions[#versions + 1] = v
      end
    end
    local last = Semver.last(versions) --[[@as TaggedSemver?]]
    if last then
      return {
        branch = branch,
        version = last,
        tag = last.tag,
        commit = meta.remote.tags[last.tag],
      }
    end
  end
  local commit = meta.remote.branches[branch]
  if not commit and meta.branch == branch and not meta.tag then
    commit = meta.commit
  end
  return { branch = branch, commit = commit }
end

---@param repo string
function M.get_origin(repo)
  local meta = M.read(repo)
  return meta and meta.url
end

--- Record the commit of a copy that was installed by the bootstrap snippet,
--- so it doesn't need to be downloaded again on the first update.
---@param dir string
---@param archive string the tarball the bootstrap snippet downloaded
---@param repo string owner/name
---@param branch string the branch that was downloaded
function M.adopt(dir, archive, repo, branch)
  if M.read(dir) then
    return
  end
  local commit = require("lazy.manage.github").tarball_commit(archive)
  if not commit then
    return
  end
  M.write(dir, {
    url = Config.options.git.url_format:format(repo),
    repo = repo,
    commit = commit,
    branch = branch,
    remote = { default_branch = branch, branches = { [branch] = commit }, etags = {} },
  })
end

--- Refresh the remote information of a plugin from the GitHub API.
--- Updates `meta.remote` in place and returns an error message on failure.
---@async
---@param plugin LazyPlugin
---@param meta TarzyMeta
---@param opts? {tags?:boolean, head?:boolean}
---@return string? err
function M.fetch(plugin, meta, opts)
  local Github = require("lazy.manage.github")
  opts = opts or {}
  local remote = meta.remote
  local repo = meta.repo

  local function default_branch()
    local res, err = Github.api("/repos/" .. repo, { what = repo })
    if not res then
      return err
    end
    remote.default_branch = res.json and res.json.default_branch or remote.default_branch
    if not remote.default_branch then
      return "Could not find the default branch of " .. repo
    end
  end

  if not plugin.branch and not remote.default_branch then
    local err = default_branch()
    if err then
      return err
    end
  end

  -- the branch head is not needed for plugins pinned to a commit, tag or with `pin`
  local pinned = plugin.commit or plugin.tag or plugin.pin
  if opts.head ~= false and (not pinned or Config.options.checker.check_pinned) then
    local function head(retry)
      local branch = assert(M.get_branch(plugin, meta))
      local key = "branch:" .. branch
      local res, err = Github.api("/repos/" .. repo .. "/commits/" .. branch, {
        accept = "application/vnd.github.sha",
        etag = remote.branches[branch] and remote.etags[key] or nil,
        what = repo .. " branch `" .. branch .. "`",
      })
      if not res then
        -- the default branch may have been renamed
        if retry and not plugin.branch and err and err:find("not found", 1, true) then
          err = default_branch()
          return err or head(false)
        end
        return err
      end
      if res.status ~= 304 then
        local sha = vim.trim(res.body)
        if not sha:match("^%x+$") then
          return "Unexpected response for " .. repo .. " branch `" .. branch .. "`"
        end
        remote.branches[branch] = sha
        remote.etags[key] = res.headers.etag
      end
    end
    local err = head(true)
    if err then
      return err
    end
  end

  if opts.tags or M.needs_tags(plugin) then
    local list, err = Github.api_list("/repos/" .. repo .. "/tags?per_page=100", {
      etag = remote.tags and remote.etags.tags or nil,
      what = repo .. " tags",
    })
    if not list then
      return err
    end
    if not list.not_modified then
      local tags = {}
      for _, tag in ipairs(list.items) do
        if type(tag) == "table" and tag.name and tag.commit and tag.commit.sha then
          tags[tag.name] = tag.commit.sha
        end
      end
      remote.tags = tags
      remote.etags.tags = list.etag
    end
  end
end

return M
