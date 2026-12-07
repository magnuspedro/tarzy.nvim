local Util = require("lazy.util")

local M = {}

---@alias LazyDiff {commit:string} | {from:string, to:string}
---@alias LazyDiffFun fun(plugin:LazyPlugin, diff:LazyDiff)

M.handlers = {

  ---@type LazyDiffFun
  browser = function(plugin, diff)
    if plugin.url then
      local repo = require("lazy.manage.github").repo(plugin.url)
      local url = repo and ("https://" .. require("lazy.manage.github").host() .. "/" .. repo)
        or plugin.url:gsub("%.git$", "")
      if diff.commit then
        Util.open(url .. "/commit/" .. diff.commit)
      else
        Util.open(url .. "/compare/" .. diff.from .. ".." .. diff.to)
      end
    else
      Util.error("No url for " .. plugin.name)
    end
  end,

  -- Plugins are installed without git history, so the other diff views
  -- fall back to the GitHub compare view.
  ---@type LazyDiffFun
  git = function(plugin, diff)
    return M.handlers.browser(plugin, diff)
  end,
  ---@type LazyDiffFun
  terminal_git = function(plugin, diff)
    return M.handlers.browser(plugin, diff)
  end,
  ---@type LazyDiffFun
  ["diffview.nvim"] = function(plugin, diff)
    return M.handlers.browser(plugin, diff)
  end,
}

return M
