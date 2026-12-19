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

  vim.health.info("Configured provider: " .. tostring(config.options.provider))

  local found_any = false
  for _, st in ipairs(providers.detect_all()) do
    if st.available then
      found_any = true
      local detail = st.path or "available"
      if st.note then
        detail = detail .. " (" .. st.note .. ")"
      end
      if st.configured then
        vim.health.ok(string.format("%s (%s) — %s", st.name, st.label, detail))
      else
        vim.health.warn(string.format("%s (%s) — %s", st.name, st.label, detail))
      end
    else
      local reason = st.note or "not found"
      vim.health.info(string.format("%s (%s) — %s", st.name, st.label, reason))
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
    vim.health.error(err or "No local AI agent found. Install claude, codex, agy, opencode, grok, copilot, gemini, or start ollama.")
  else
    vim.health.error(err or "Configured provider is unavailable")
  end
end

return M
