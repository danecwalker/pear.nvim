local config = require("pear.config")
local providers = require("pear.providers")

local M = {}

function M.check()
  vim.health.start("pear.nvim")

  if vim.fn.has("nvim-0.10") == 1 then
    vim.health.ok("Neovim >= 0.10 detected (" .. tostring(vim.version()) .. ")")
  else
    vim.health.error("pear.nvim requires Neovim >= 0.10 (for vim.system)")
  end

  vim.health.info("Mode: " .. tostring(config.options.mode) .. " | Configured provider: " .. tostring(config.options.provider))

  local found_any = false
  for _, name in ipairs(providers.list_names()) do
    local adapter = providers.get(name)
    local pcfg = config.options.providers[name] or {}
    if adapter and adapter.is_available(pcfg) then
      found_any = true
      local loc = pcfg.cmd and vim.fn.exepath(pcfg.cmd) or pcfg.endpoint or "available"
      vim.health.ok(string.format("%s (%s) — %s", name, adapter.label, loc))
    else
      vim.health.warn(string.format("%s (%s) — not found on PATH", name, adapter and adapter.label or name))
    end
  end

  local info = providers.active_info()
  local active, err = providers.resolve()
  if active and info then
    vim.health.ok(string.format(
      "Active provider: %s (model: %s, effort: %s)",
      info.provider,
      info.model,
      info.effort or "default"
    ))
  elseif not found_any then
    vim.health.error(err or "No local AI CLI found. Install claude, codex, gemini, or ollama.")
  else
    vim.health.error(err or "Configured provider is unavailable")
  end
end

return M
