local detect = require("pear.providers.detect")

local M = {
  name = "codex",
  label = "OpenAI Codex CLI (ChatGPT Plus/Pro)",
}

local DEFAULT_EFFORTS = {
  { id = "low", label = "low — Fast responses with lighter reasoning" },
  { id = "medium", label = "medium — Balanced speed & reasoning" },
  { id = "high", label = "high — Deeper reasoning" },
  { id = "xhigh", label = "xhigh — Extra high reasoning" },
}

local function read_codex_config()
  local lines = detect.read_lines_cached("~/.codex/config.toml")
  if not lines then
    return nil, nil
  end
  local model, effort = nil, nil
  for _, l in ipairs(lines) do
    -- Only inspect top-level keys before first [table]
    if l:match("^%s*%[") then
      break
    end
    local m = l:match('^%s*model%s*=%s*"([^"]+)"')
    if m then
      model = m
    end
    local e = l:match('^%s*model_reasoning_effort%s*=%s*"([^"]+)"')
    if e then
      effort = e
    end
  end
  return model, effort
end

local function read_models_cache()
  local decoded = detect.read_json_cached("~/.codex/models_cache.json")
  if decoded and type(decoded.models) == "table" then
    return decoded.models
  end
  return nil
end

local function bin(cfg)
  return detect.find_bin((cfg and cfg.cmd) or "codex")
end

function M.is_available(cfg)
  return bin(cfg) ~= nil
end

function M.status(cfg)
  local path = bin(cfg)
  local auth = detect.check_auth_files({ "~/.codex/auth.json", "~/.codex/config.toml" })
  return {
    available = path ~= nil,
    path = path,
    configured = auth,
    note = auth and "configured" or "run `codex` to sign in",
  }
end

function M.default_model()
  local m = read_codex_config()
  return m or "codex-default"
end

function M.default_effort()
  local _, e = read_codex_config()
  return e or "low"
end

function M.list_efforts(cfg)
  local target_model = (cfg and cfg.model) or M.default_model()
  local cached = read_models_cache()
  if cached then
    for _, entry in ipairs(cached) do
      if entry.slug == target_model and type(entry.supported_reasoning_levels) == "table" and #entry.supported_reasoning_levels > 0 then
        local out = {}
        for _, lvl in ipairs(entry.supported_reasoning_levels) do
          if lvl.effort then
            table.insert(out, {
              id = lvl.effort,
              label = lvl.description and (lvl.effort .. " — " .. lvl.description) or lvl.effort,
            })
          end
        end
        if #out > 0 then
          return out
        end
      end
    end
  end
  return DEFAULT_EFFORTS
end

function M.list_models(cfg, on_done)
  local cached = read_models_cache()
  local items = {}
  local seen = {}

  if cached then
    for _, entry in ipairs(cached) do
      if type(entry.slug) == "string" and entry.slug ~= "" and not seen[entry.slug] then
        seen[entry.slug] = true
        local lbl = (entry.display_name and entry.display_name ~= entry.slug)
            and string.format("%s (%s)", entry.slug, entry.display_name)
          or entry.slug
        table.insert(items, { id = entry.slug, label = lbl })
      end
    end
  end

  local def_model = (cfg and cfg.model) or read_codex_config()
  if def_model and not seen[def_model] then
    table.insert(items, 1, { id = def_model, label = def_model .. " (config.toml)" })
  end

  if #items == 0 then
    items = {
      { id = "gpt-5-codex", label = "gpt-5-codex" },
      { id = "o3", label = "o3" },
    }
  end

  vim.schedule(function()
    on_done(nil, items)
  end)
end

function M.complete(prompt_text, cfg, on_done)
  local cmd = bin(cfg) or ((cfg and cfg.cmd) or "codex")
  local args = {
    cmd,
    "exec",
    "--skip-git-repo-check",
  }
  if cfg and cfg.model and cfg.model ~= "" then
    table.insert(args, "-m")
    table.insert(args, cfg.model)
  end
  if cfg and cfg.effort and cfg.effort ~= "" then
    table.insert(args, "-c")
    table.insert(args, string.format('model_reasoning_effort="%s"', cfg.effort))
  end
  if cfg and cfg.extra_args then
    vim.list_extend(args, cfg.extra_args)
  end
  table.insert(args, "-")

  local handle = vim.system(args, {
    stdin = prompt_text,
    text = true,
    timeout = (cfg and cfg.timeout_ms) or 45000,
  }, function(res)
    vim.schedule(function()
      if res.signal and res.signal ~= 0 then
        on_done("cancelled", nil)
      elseif res.code ~= 0 then
        local msg = (res.stderr and res.stderr ~= "" and res.stderr) or ("codex exited with code " .. tostring(res.code))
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
