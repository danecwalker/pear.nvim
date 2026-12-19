-- GitHub Copilot CLI provider (`copilot -p`).
local detect = require("pear.providers.detect")

local M = {
  name = "copilot",
  label = "GitHub Copilot CLI",
}

local function bin(cfg)
  return detect.find_bin((cfg and cfg.cmd) or "copilot")
end

function M.is_available(cfg)
  return bin(cfg) ~= nil
end

function M.status(cfg)
  local path = bin(cfg)
  local auth = detect.check_auth_files({
    "~/.copilot/config.json",
    "~/.config/github-copilot/hosts.json",
    "~/.config/github-copilot/apps.json",
  })
  return {
    available = path ~= nil,
    path = path,
    configured = auth,
    note = auth and "configured" or "run `copilot login` if needed",
  }
end

function M.default_model(cfg)
  return (cfg and cfg.model) or "auto"
end

function M.complete(prompt_text, cfg, on_done)
  local exe = bin(cfg)
  if not exe then
    vim.schedule(function()
      on_done("copilot not found", nil)
    end)
    return nil
  end
  local args = { exe, "--no-custom-instructions" }
  if cfg and cfg.model and cfg.model ~= "" then
    table.insert(args, "--model")
    table.insert(args, cfg.model)
  end
  if cfg and cfg.extra_args then
    vim.list_extend(args, cfg.extra_args)
  end
  table.insert(args, "-p")
  table.insert(args, prompt_text)

  local handle = vim.system(args, {
    text = true,
    timeout = (cfg and cfg.timeout_ms) or 60000,
  }, function(res)
    vim.schedule(function()
      if res.signal and res.signal ~= 0 then
        on_done("cancelled", nil)
      elseif res.code ~= 0 then
        local msg = (res.stderr and res.stderr ~= "" and res.stderr) or ("copilot exited with code " .. tostring(res.code))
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
