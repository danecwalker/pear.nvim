local detect = require("pear.providers.detect")

local M = {
  name = "gemini",
  label = "Gemini CLI",
}

local function bin(cfg)
  return detect.find_bin((cfg and cfg.cmd) or "gemini")
end

function M.is_available(cfg)
  return bin(cfg) ~= nil
end

function M.status(cfg)
  local path = bin(cfg)
  if not path then
    return { available = false, path = nil, configured = false, note = "not found" }
  end
  local auth = detect.check_auth_files({ "~/.gemini/settings.json", "~/.gemini/oauth_creds.json" })
  return {
    available = true,
    path = path,
    configured = auth,
    note = auth and "configured" or nil,
  }
end

function M.complete(prompt_text, cfg, on_done)
  local cmd = bin(cfg) or ((cfg and cfg.cmd) or "gemini")
  local args = { cmd }
  if cfg and cfg.model and cfg.model ~= "" then
    table.insert(args, "-m")
    table.insert(args, cfg.model)
  end
  if cfg and cfg.extra_args then
    vim.list_extend(args, cfg.extra_args)
  end
  table.insert(args, "-p")
  table.insert(args, prompt_text)

  local handle = vim.system(args, {
    text = true,
    timeout = (cfg and cfg.timeout_ms) or 45000,
  }, function(res)
    vim.schedule(function()
      if res.signal and res.signal ~= 0 then
        on_done("cancelled", nil)
      elseif res.code ~= 0 then
        local msg = (res.stderr and res.stderr ~= "" and res.stderr) or ("gemini exited with code " .. tostring(res.code))
        on_done(vim.trim(msg), nil)
      else
        on_done(nil, vim.trim(res.stdout or ""))
      end
    end)
  end)

  return {
    cancel = function()
      pcall(function()
        handle:kill("sigterm")
      end)
    end,
  }
end

return M
