-- tarzy.nvim Bootstrapper
-- Usage:
-- ```lua
-- load(vim.fn.system("curl -s https://raw.githubusercontent.com/magnuspedro/tarzy.nvim/main/bootstrap.lua"))()
-- ```
local M = {}

function M.setup()
  local uv = vim.uv or vim.loop
  if vim.env.LAZY_STDPATH then
    local root = vim.fn.fnamemodify(vim.env.LAZY_STDPATH, ":p"):gsub("[\\/]$", "")
    for _, name in ipairs({ "config", "data", "state", "cache" }) do
      vim.env[("XDG_%s_HOME"):format(name:upper())] = root .. "/" .. name
    end
  end

  if vim.env.LAZY_PATH and not uv.fs_stat(vim.env.LAZY_PATH) then
    vim.env.LAZY_PATH = nil
  end

  local lazypath = vim.env.LAZY_PATH or vim.fn.stdpath("data") .. "/lazy/tarzy.nvim"
  if not vim.env.LAZY_PATH and not uv.fs_stat(lazypath) then
    vim.api.nvim_echo({
      {
        "Downloading tarzy.nvim\n\n",
        "DiagnosticInfo",
      },
    }, true, {})
    vim.fn.mkdir(lazypath, "p")
    -- the archive is kept until setup() has read the installed commit from it
    local archive = lazypath .. "/.tarzy-bootstrap.tar.gz"
    local url = "https://codeload.github.com/magnuspedro/tarzy.nvim/tar.gz/main"
    local ok, out = pcall(vim.fn.system, { "curl", "-fsSL", "-o", archive, url })
    if ok and vim.v.shell_error == 0 then
      ok, out = pcall(vim.fn.system, { "tar", "-xzf", archive, "--strip-components=1", "-C", lazypath })
    end
    if not ok or vim.v.shell_error ~= 0 then
      vim.fn.delete(lazypath, "rf")
      vim.api.nvim_echo({
        { "Failed to download tarzy.nvim\n", "ErrorMsg" },
        { vim.trim(out or ""), "WarningMsg" },
        { "\nPress any key to exit...", "MoreMsg" },
      }, true, {})
      vim.fn.getchar()
      os.exit(1)
    end
  end
  vim.opt.rtp:prepend(lazypath)
end
M.setup()

return M
