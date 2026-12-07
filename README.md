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
  local archive = lazypath .. "/tarzy.tar.gz"
  local out = vim.fn.system({
    "curl", "-fsSL", "-o", archive,
    "https://codeload.github.com/magnuspedro/tarzy.nvim/tar.gz/main",
  })
  if vim.v.shell_error ~= 0 then
    error("Failed to download tarzy.nvim:\n" .. out)
  end
  vim.fn.system({ "tar", "-xzf", archive, "--strip-components=1", "-C", lazypath })
  vim.fn.delete(archive)
end
vim.opt.rtp:prepend(lazypath)

require("lazy").setup({
  spec = {
    { "magnuspedro/tarzy.nvim" }, -- let tarzy.nvim update itself
    -- your plugins
  },
})
```

The Lua module is still called `lazy`, so existing lazy.nvim configurations keep working.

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

The documentation below is from lazy.nvim and applies to tarzy.nvim as well.

---

<h4 align="center">
  <a href="https://lazy.folke.io/installation">Install</a>
  ·
  <a href="https://lazy.folke.io/configuration">Configure</a>
  ·
  <a href="https://lazy.folke.io">Docs</a>
</h4>

<div align="center"><p>
    <a href="https://github.com/folke/lazy.nvim/releases/latest">
      <img alt="Latest release" src="https://img.shields.io/github/v/release/folke/lazy.nvim?style=for-the-badge&logo=starship&color=C9CBFF&logoColor=D9E0EE&labelColor=302D41&include_prerelease&sort=semver" />
    </a>
    <a href="https://github.com/folke/lazy.nvim/pulse">
      <img alt="Last commit" src="https://img.shields.io/github/last-commit/folke/lazy.nvim?style=for-the-badge&logo=starship&color=8bd5ca&logoColor=D9E0EE&labelColor=302D41"/>
    </a>
    <a href="https://github.com/folke/lazy.nvim/blob/main/LICENSE">
      <img alt="License" src="https://img.shields.io/github/license/folke/lazy.nvim?style=for-the-badge&logo=starship&color=ee999f&logoColor=D9E0EE&labelColor=302D41" />
    </a>
    <a href="https://github.com/folke/lazy.nvim/stargazers">
      <img alt="Stars" src="https://img.shields.io/github/stars/folke/lazy.nvim?style=for-the-badge&logo=starship&color=c69ff5&logoColor=D9E0EE&labelColor=302D41" />
    </a>
    <a href="https://github.com/folke/lazy.nvim/issues">
      <img alt="Issues" src="https://img.shields.io/github/issues/folke/lazy.nvim?style=for-the-badge&logo=bilibili&color=F5E0DC&logoColor=D9E0EE&labelColor=302D41" />
    </a>
    <a href="https://github.com/folke/lazy.nvim">
      <img alt="Repo Size" src="https://img.shields.io/github/repo-size/folke/lazy.nvim?color=%23DDB6F2&label=SIZE&logo=codesandbox&style=for-the-badge&logoColor=D9E0EE&labelColor=302D41" />
    </a>
    <a href="https://twitter.com/intent/follow?screen_name=folke">
      <img alt="follow on Twitter" src="https://img.shields.io/twitter/follow/folke?style=for-the-badge&logo=twitter&color=8aadf3&logoColor=D9E0EE&labelColor=302D41" />
    </a>
</div>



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