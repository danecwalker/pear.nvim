-- OpenCode CLI provider (`opencode run`).
local detect = require("pear.providers.detect")

local M = {
  name = "opencode",
  label = "OpenCode CLI",
}

local function bin(cfg)
  return detect.find_bin((cfg and cfg.cmd) or "opencode")
end

function M.is_available(cfg)
  return bin(cfg) ~= nil
end

function M.status(cfg)
  local path = bin(cfg)
  local auth = detect.check_auth_files({
    "~/.local/share/opencode/auth.json",
    "~/.config/opencode/opencode.json",
  })
  return {
    available = path ~= nil,
    path = path,
    configured = auth,
    note = auth and "configured" or "run `opencode auth` if needed",
  }
end

function M.default_model(cfg)
  return (cfg and cfg.model) or "opencode"
end

function M.list_models(cfg, on_done)
  local exe = bin(cfg)
  if not exe then
    vim.schedule(function()
      on_done("opencode not found", nil)
    end)
    return
  end
  vim.system({ exe, "models" }, { text = true, timeout = 10000 }, function(res)
    vim.schedule(function()
      if res.code ~= 0 then
        on_done("failed to fetch models from `opencode models`", nil)
        return
      end
      local items = {}
      local clean = (res.stdout or ""):gsub("\27%[[0-9;]*[A-Za-z]", "")
      for _, line in ipairs(vim.split(clean, "\n", { plain = true })) do
        local id = vim.trim(line)
        if id ~= "" and id:find("/", 1, true) then
          table.insert(items, { id = id, label = id })
        end
      end
      if #items == 0 then
        on_done("no models reported by `opencode models`", nil)
      else
        on_done(nil, items)
      end
    end)
  end)
end

function M.complete(prompt_text, cfg, on_done)
  local exe = bin(cfg)
  if not exe then
    vim.schedule(function()
      on_done("opencode not found", nil)
    end)
    return nil
  end
  local args = { exe, "run" }
  if cfg and cfg.model and cfg.model ~= "" then
    table.insert(args, "-m")
    table.insert(args, cfg.model)
  end
  if cfg and cfg.extra_args then
    vim.list_extend(args, cfg.extra_args)
  end
  table.insert(args, prompt_text)

  local handle = vim.system(args, {
    text = true,
    timeout = (cfg and cfg.timeout_ms) or 60000,
  }, function(res)
    vim.schedule(function()
      if res.signal and res.signal ~= 0 then
        on_done("cancelled", nil)
      elseif res.code ~= 0 then
        local msg = (res.stderr and res.stderr ~= "" and res.stderr) or ("opencode exited with code " .. tostring(res.code))
        on_done(vim.trim(msg), nil)
      else
        local out = (res.stdout or ""):gsub("\27%[[0-9;]*[A-Za-z]", "")
        on_done(nil, vim.trim(out))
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
