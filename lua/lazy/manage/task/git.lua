-- Plugin install/update tasks.
--
-- Plugins are downloaded as tarballs from GitHub instead of being cloned.
-- The task names are kept from lazy.nvim (`git.clone`, `git.fetch`, ...),
-- so the rest of the code and user configs keep working.
local Async = require("lazy.async")
local Config = require("lazy.core.config")
local Git = require("lazy.manage.git")
local Github = require("lazy.manage.github")
local Lock = require("lazy.manage.lock")
local Util = require("lazy.util")

local throttle = {}
throttle.running = 0
throttle.waiting = {} ---@type Async[]
throttle.timer = vim.uv.new_timer()

function throttle.next()
  throttle.running = 0
  while #throttle.waiting > 0 and throttle.running < Config.options.git.throttle.rate do
    ---@type Async
    local task = table.remove(throttle.waiting, 1)
    task:resume()
    throttle.running = throttle.running + 1
  end
  if throttle.running == 0 then
    throttle.timer:stop()
  end
end

function throttle.wait()
  if not Config.options.git.throttle.enabled then
    return
  end
  if not throttle.timer:is_active() then
    throttle.timer:start(0, Config.options.git.throttle.duration, vim.schedule_wrap(throttle.next))
  end
  local running = Async.running()
  if throttle.running < Config.options.git.throttle.rate then
    throttle.running = throttle.running + 1
  else
    table.insert(throttle.waiting, running)
    coroutine.yield("waiting")
    running:suspend()
    coroutine.yield("")
  end
end

---@param plugin LazyPlugin
local function cooldown(plugin)
  if not plugin._.last_check then
    return false
  end
  local delta = (vim.uv.now() - plugin._.last_check) / 1000
  return delta < Config.options.git.cooldown
end

---@param dir string
local function rm(dir)
  local stat = vim.uv.fs_lstat(dir)
  if not stat then
    return
  end
  if stat.type ~= "directory" then
    vim.uv.fs_unlink(dir)
    return
  end
  Util.walk(dir, function(path, _, type)
    if type == "directory" then
      vim.uv.fs_rmdir(path)
    else
      vim.uv.fs_unlink(path)
    end
  end)
  vim.uv.fs_rmdir(dir)
end

---@param plugin LazyPlugin
---@return string
local function get_repo(plugin)
  local repo = Github.repo(plugin.url)
  if not repo then
    error(
      ("Only GitHub plugins can be installed, but `%s` uses `%s`.\nFor other plugins, use `dir = ...` with a local copy."):format(
        plugin.name,
        tostring(plugin.url)
      ),
      0
    )
  end
  return repo
end

--- Download `ref` of the plugin and install it in place of the current plugin directory.
---@async
---@param task LazyTask
---@param meta TarzyMeta
---@param ref string branch, tag or commit to download
---@return string commit the installed commit
local function install(task, meta, ref)
  local plugin = task.plugin
  local dir = plugin.dir:gsub("/+$", "")
  local tmp = dir .. ".tarzy-tmp"
  rm(tmp)
  vim.fn.mkdir(tmp .. "/src", "p")

  local ok, err = pcall(function()
    task:log("Downloading " .. meta.repo .. "@" .. ref)
    local archive = tmp .. "/archive.tar.gz"
    local dl_ok, dl_err = Github.download(meta.repo, ref, archive)
    if not dl_ok then
      error(dl_err, 0)
    end

    local commit = Github.tarball_commit(archive)
    if not commit and ref:match("^" .. ("%x"):rep(40) .. "$") then
      commit = ref
    end
    if not commit then
      local res, api_err = Github.api("/repos/" .. meta.repo .. "/commits/" .. ref, {
        accept = "application/vnd.github.sha",
        what = meta.repo .. "@" .. ref,
      })
      commit = res and vim.trim(res.body) or error(api_err, 0)
    end

    task:log("Extracting " .. commit:sub(1, 7))
    -- run tar from inside the target directory, so paths never contain a drive letter (Windows)
    if
      not task:spawn("tar", {
        args = { "-xzf", "../archive.tar.gz", "--strip-components=1" },
        cwd = tmp .. "/src",
      })
    then
      error("Failed to extract the tarball of " .. meta.repo .. "@" .. ref, 0)
    end

    meta.commit = commit
    Git.write(tmp .. "/src", meta)

    -- swap the new directory in place of the old one
    local old = tmp .. "/old"
    if vim.uv.fs_stat(dir) then
      local mv_ok, mv_err = vim.uv.fs_rename(dir, old)
      if not mv_ok then
        error("Failed to replace " .. dir .. ": " .. tostring(mv_err) .. "\nIs a file of this plugin in use?", 0)
      end
    end
    local mv_ok, mv_err = vim.uv.fs_rename(tmp .. "/src", dir)
    if not mv_ok then
      if vim.uv.fs_stat(old) then
        vim.uv.fs_rename(old, dir)
      end
      error("Failed to install " .. dir .. ": " .. tostring(mv_err), 0)
    end
  end)
  rm(tmp)
  if not ok then
    error(err, 0)
  end
  return meta.commit
end

---@type table<string, LazyTaskDef>
local M = {}

--- Formats commits from the GitHub API like `git log --pretty=format:'%h %s (%cr)'`
---@param commits any[] newest first
local function format_commits(commits)
  local lines = {}
  for _, c in ipairs(commits) do
    if type(c) == "table" and c.sha and c.commit then
      local msg = (c.commit.message or ""):match("^[^\n]*")
      local date = c.commit.committer and c.commit.committer.date or c.commit.author and c.commit.author.date
      lines[#lines + 1] = ("%s %s (%s)"):format(c.sha:sub(1, 7), msg, Github.relative(date))
    end
  end
  return lines
end

--- Commits in `to` that are not in `from`, newest first.
---@async
---@param repo string
---@param from string
---@param to string
---@return string[]?, string?
local function compare(repo, from, to)
  if from:sub(1, 7) == to:sub(1, 7) then
    return {}
  end
  local res, err = Github.api(("/repos/%s/compare/%s...%s"):format(repo, from, to), { what = repo .. " commits" })
  if not res then
    return nil, err
  end
  local commits = res.json and res.json.commits or {}
  local reversed = {}
  for i = #commits, 1, -1 do
    reversed[#reversed + 1] = commits[i]
  end
  return format_commits(reversed)
end

--- Number of commits to show for `:Lazy log`, from `git.log` (only `-N` is supported).
local function log_count()
  for _, arg in ipairs(Config.options.git.log or {}) do
    local n = tonumber(tostring(arg):match("^%-n?(%d+)$") or tostring(arg):match("^%-%-max%-count=(%d+)$"))
    if n then
      return n
    end
  end
  return 8
end

M.log = {
  ---@param opts {updated?:boolean, check?: boolean}
  skip = function(plugin, opts)
    if plugin._.is_local then
      return true
    end
    if opts.check and plugin.pin then
      return true
    end
    if opts.updated and not (plugin._.updated and plugin._.updated.from ~= plugin._.updated.to) then
      return true
    end
    return Git.read(plugin.dir) == nil
  end,
  ---@async
  ---@param opts {args?: string[], updated?:boolean, check?:boolean}
  run = function(self, opts)
    local meta = assert(Git.read(self.plugin.dir))
    local lines, err

    if opts.updated then
      lines, err = compare(meta.repo, self.plugin._.updated.from, self.plugin._.updated.to or meta.commit)
    elseif opts.check then
      local info = assert(Git.info(self.plugin.dir))
      local target = assert(Git.get_target(self.plugin))
      if not target.commit then
        for k, v in pairs(target) do
          error(k .. " '" .. v .. "' not found")
        end
        error("no target commit found")
      end
      if Git.eq(info, target) then
        if Config.options.checker.check_pinned then
          local last_commit = Git.get_commit(self.plugin.dir, target.branch, true)
          if last_commit and not Git.eq(info, { commit = last_commit }) then
            self.plugin._.outdated = true
          end
        end
        return
      end
      self.plugin._.updates = { from = info, to = target }
      lines, err = compare(meta.repo, info.commit, target.commit)
    else
      local res
      res, err = Github.api(
        ("/repos/%s/commits?sha=%s&per_page=%d"):format(meta.repo, meta.commit, log_count()),
        { what = meta.repo .. " commits" }
      )
      lines = res and format_commits(res.json or {})
    end

    if not lines then
      -- the log is informational: don't fail the update when it can't be fetched
      self:warn(err or "Failed to fetch the commit log")
      return
    end
    if #lines > 0 then
      self:log(table.concat(lines, "\n"))
    end
  end,
}

M.clone = {
  skip = function(plugin)
    return plugin._.installed or plugin._.is_local
  end,
  ---@async
  ---@param opts {lockfile?:boolean}
  run = function(self, opts)
    throttle.wait()
    local plugin = self.plugin
    ---@type TarzyMeta
    local meta = {
      url = plugin.url,
      repo = get_repo(plugin),
      commit = "",
      remote = { branches = {}, etags = {} },
    }

    local lock = opts.lockfile and Lock.get(plugin) or nil
    local ref ---@type string

    if lock and lock.commit then
      -- restore the locked commit without any API requests
      meta.branch = plugin.branch or lock.branch
      if not plugin.branch then
        meta.remote.default_branch = lock.branch
      end
      ref = lock.commit
      if Git.needs_tags(plugin) then
        -- needed to show the installed version, but not to install
        local err = Git.fetch(plugin, meta, { head = false })
        if err then
          self:warn(err)
        end
      end
    else
      -- only request the default branch and tags when they are needed
      local err = Git.fetch(plugin, meta, { head = false })
      if err then
        error(err, 0)
      end
      local target = assert(Git.get_target(plugin, meta))
      meta.branch = target.branch
      meta.tag = target.tag
      ref = target.commit or target.tag or target.branch
    end

    if vim.fn.isdirectory(plugin.dir) == 1 then
      require("lazy.manage.task.fs").clean.run(self, {})
    end

    local marker = plugin.dir .. ".cloning"
    Util.write_file(marker, "")

    local commit = install(self, meta, ref)
    if ref == meta.branch then
      -- we now know the head of the branch
      meta.remote.branches[ref] = commit
      Git.write(plugin.dir, meta)
    end

    plugin._.cloned = true
    plugin._.installed = true
    plugin._.dirty = true
    vim.uv.fs_unlink(marker)
  end,
}

-- Branches are part of the tarball download, nothing to set up.
M.branch = {
  skip = function()
    return true
  end,
  run = function() end,
}

-- check and switch origin
M.origin = {
  skip = function(plugin)
    if not plugin._.installed or plugin._.is_local then
      return true
    end
    local meta = Git.read(plugin.dir)
    return meta ~= nil and meta.url == plugin.url
  end,
  ---@async
  ---@param opts {check?:boolean, lockfile?:boolean}
  run = function(self, opts)
    local origin = Git.get_origin(self.plugin.dir)
    if opts.check then
      if not origin then
        self:error({
          "This plugin was not installed by tarzy.nvim.",
          "Please run update to reinstall it",
        })
        return
      end
      self:error({
        "Origin has changed:",
        "  * old: " .. origin,
        "  * new: " .. self.plugin.url,
        "Please run update to fix",
      })
      return
    end
    require("lazy.manage.task.fs").clean.run(self, opts)
    M.clone.run(self, opts)
  end,
}

-- Local changes can't be detected without git.
M.status = {
  skip = function()
    return true
  end,
  run = function() end,
}

-- refresh the remote information (branch head and tags) from GitHub
M.fetch = {
  skip = function(plugin)
    return not plugin._.installed or plugin._.is_local or cooldown(plugin) or Git.read(plugin.dir) == nil
  end,

  ---@async
  run = function(self)
    throttle.wait()
    local meta = assert(Git.read(self.plugin.dir))
    -- the url may have been changed from ssh to https or similar
    meta.repo = get_repo(self.plugin)
    local err = Git.fetch(self.plugin, meta)
    if err then
      error(err, 0)
    end
    Git.write(self.plugin.dir, meta)
    self.plugin._.last_check = vim.uv.now()
  end,
}

-- install the target commit
M.checkout = {
  skip = function(plugin)
    return not plugin._.installed or plugin._.is_local
  end,

  ---@async
  ---@param opts {lockfile?:boolean}
  run = function(self, opts)
    local meta = Git.read(self.plugin.dir)
    if not meta then
      return
    end
    local info = assert(Git.info(self.plugin.dir))
    local target = assert(Git.get_target(self.plugin, meta))

    -- if the plugin is pinned and we did not just clone it,
    -- then don't update
    if self.plugin.pin and not self.plugin._.cloned then
      target = info
    end

    local lock
    if opts.lockfile then
      -- restore to the lock if it exists
      lock = Lock.get(self.plugin)
      if lock then
        ---@diagnostic disable-next-line: cast-local-type
        target = lock
      end
    end

    -- don't download again if the target is already installed
    if Git.eq(info, target) then
      if not self.plugin._.cloned then
        self.plugin._.updated = {
          from = info.commit,
          to = info.commit,
        }
      end
      if target.branch and (meta.branch ~= target.branch or meta.tag ~= target.tag) then
        meta.branch, meta.tag = target.branch, target.tag
        Git.write(self.plugin.dir, meta)
      end
      return
    end

    local ref = target.commit
    if not ref then
      if target.tag then
        ref = target.tag
      else
        error(("No commit found for branch `%s`. Please run update"):format(tostring(target.branch)), 0)
      end
    end

    throttle.wait()
    meta.branch = target.branch or meta.branch
    meta.tag = target.tag
    local commit = install(self, meta, ref)

    if not self.plugin._.cloned then
      self.plugin._.updated = {
        from = info.commit,
        to = commit,
      }
      if self.plugin._.updated.from ~= self.plugin._.updated.to then
        self.plugin._.dirty = true
      end
    end
  end,
}
return M
