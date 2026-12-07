# tarzy.nvim

**tarzy.nvim** is a fork of [lazy.nvim](https://github.com/folke/lazy.nvim) that installs plugins
by downloading tarballs from GitHub instead of cloning them with git.
Everything else works like lazy.nvim: the same specs, lazy-loading, UI, lockfile and commands.

## Requirements

- Neovim >= **0.8.0** (built with **LuaJIT**)
- `curl` and `tar` (included in macOS, most Linux distributions and Windows 10+). Git is not needed.
- Plugins hosted on GitHub. Plugins from other hosts can be used with `dir = "..."` and a local copy.

## Installation

```lua
local lazypath = vim.fn.stdpath("data") .. "/lazy/tarzy.nvim"
if not (vim.uv or vim.loop).fs_stat(lazypath) then
  vim.fn.mkdir(lazypath, "p")
  -- tarzy.nvim reads the installed commit from the archive and then deletes it
  local archive = lazypath .. "/.tarzy-bootstrap.tar.gz"
  local url = "https://codeload.github.com/magnuspedro/tarzy.nvim/tar.gz/main"
  local out = vim.fn.system({ "curl", "-fsSL", "-o", archive, url })
  if vim.v.shell_error == 0 then
    out = vim.fn.system({ "tar", "-xzf", archive, "--strip-components=1", "-C", lazypath })
  end
  if vim.v.shell_error ~= 0 then
    vim.fn.delete(lazypath, "rf")
    error("Failed to download tarzy.nvim:\n" .. out)
  end
end
vim.opt.rtp:prepend(lazypath)

require("lazy").setup({
  spec = {
    -- your plugins
  },
})
```

tarzy.nvim updates itself like any other plugin. The Lua module is still called `lazy`,
so existing lazy.nvim configurations keep working.

## GitHub token

Installing and restoring plugins only downloads tarballs. Checking for updates, resolving
`version`/`tag` and showing commit logs use the GitHub API, which allows 60 requests per hour
without a token. Set `GITHUB_TOKEN` (or `GH_TOKEN`) to raise the limit to 5000 requests per hour
and to install private repositories, or configure it:

```lua
require("lazy").setup({
  github = {
    token = function() return vim.env.MY_TOKEN end,
  },
})
```

Results are cached with ETags, so repeated checks of unchanged plugins don't use up the limit.

## Differences from lazy.nvim

- Plugins are downloaded as tarballs. Each plugin directory has a `.tarzy.json` file
  with the installed commit instead of a `.git` directory.
- Only GitHub plugins can be installed.
- Git submodules are not included in GitHub tarballs.
- Every update downloads the plugin again, instead of only the changes.
- Commit logs (`:Lazy log`, update logs) are fetched from the GitHub API.
- The diff view (`<d>`) always opens the GitHub compare page in the browser.
- Local changes inside plugin directories are not detected.
- `git.log` only supports a commit count, like `{ "-8" }`.
- Plugin directories that were cloned by lazy.nvim are downloaded again on the next `:Lazy update`.
- `folke/lazy.nvim` in your spec is not needed: tarzy.nvim manages itself as `lazy.nvim`.

The documentation below is from lazy.nvim and applies to tarzy.nvim as well.

---

<div align="center"><p>
    <a href="https://github.com/magnuspedro/tarzy.nvim/commits/main">
      <img alt="Last commit" src="https://img.shields.io/github/last-commit/magnuspedro/tarzy.nvim?style=for-the-badge&logo=starship&color=8bd5ca&logoColor=D9E0EE&labelColor=302D41"/>
    </a>
    <a href="https://github.com/magnuspedro/tarzy.nvim/blob/main/LICENSE">
      <img alt="License" src="https://img.shields.io/github/license/magnuspedro/tarzy.nvim?style=for-the-badge&logo=starship&color=ee999f&logoColor=D9E0EE&labelColor=302D41" />
    </a>
    <a href="https://github.com/magnuspedro/tarzy.nvim/stargazers">
      <img alt="Stars" src="https://img.shields.io/github/stars/magnuspedro/tarzy.nvim?style=for-the-badge&logo=starship&color=c69ff5&logoColor=D9E0EE&labelColor=302D41" />
    </a>
    <a href="https://github.com/magnuspedro/tarzy.nvim/issues">
      <img alt="Issues" src="https://img.shields.io/github/issues/magnuspedro/tarzy.nvim?style=for-the-badge&logo=bilibili&color=F5E0DC&logoColor=D9E0EE&labelColor=302D41" />
    </a>
</p></div>

<h4 align="center">
  lazy.nvim documentation:
  <a href="https://lazy.folke.io/installation">Install</a>
  ·
  <a href="https://lazy.folke.io/configuration">Configure</a>
  ·
  <a href="https://lazy.folke.io">Docs</a>
</h4>



**lazy.nvim** is a modern plugin manager for Neovim.

![image](https://user-images.githubusercontent.com/292349/208301737-68fb279c-ba70-43ef-a369-8c3e8367d6b1.png)

## ✨ Features

- 📦 Manage all your Neovim plugins with a powerful UI
- 🚀 Fast startup times thanks to automatic caching and bytecode compilation of Lua modules
- 💾 Plugins are downloaded as tarballs, no git required
- 🔌 Automatic lazy-loading of Lua modules and lazy-loading on events, commands, filetypes, and key mappings
- ⏳ Automatically install missing plugins before starting up Neovim, allowing you to start using it right away
- 💪 Async execution for improved performance
- 🛠️ No need to manually compile plugins
- 🧪 Correct sequencing of dependencies
- 📁 Configurable in multiple files
- 📚 Generates helptags of the headings in `README.md` files for plugins that don't have vimdocs
- 💻 Dev options and patterns for using local plugins
- 📊 Profiling tools to optimize performance
- 🔒 Lockfile `lazy-lock.json` to keep track of installed plugins
- 🔎 Automatically check for updates
- 📋 Commit, branch, tag, version, and full [Semver](https://devhints.io/semver) support
- 📈 Statusline component to see the number of pending updates
- 🎨 Automatically lazy-loads colorschemes

## ⚡️ Requirements

- Neovim >= **0.8.0** (needs to be built with **LuaJIT**)
- `curl` and `tar`
- a [Nerd Font](https://www.nerdfonts.com/) **_(optional)_**
- [luarocks](https://luarocks.org/) to install rockspecs.
  You can remove `rockspec` from `opts.pkg.sources` to disable this feature.

## 🚀 Getting Started

Check the [documentation website](https://lazy.folke.io/) for more information.