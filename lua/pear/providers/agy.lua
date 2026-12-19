local detect = require("pear.providers.detect")

local M = {
  name = "agy",
  label = "Antigravity CLI (Gemini)",
}

local DEFAULT_EFFORTS = {
  { id = "low", label = "low — Fast, light reasoning" },
  { id = "medium", label = "medium — Balanced speed & depth" },
  { id = "high", label = "high — Deeper analysis" },
  { id = "xhigh", label = "xhigh — Extra high reasoning" },
  { id = "max", label = "max — Maximum reasoning" },
}

local EFFORT_ORDER = { low = 1, medium = 2, high = 3, xhigh = 4, max = 5 }
local EFFORT_DESC = {
  low = "Fast, light reasoning",
  medium = "Balanced speed & depth",
  high = "Deeper analysis",
  xhigh = "Extra high reasoning",
  max = "Maximum reasoning",
}

-- Cached from `agy models`:
-- base_models: list of { id = base_id, label = display_base, efforts = { "low", ... }, ids = { low = "gemini-4-neon-low", ... } }
local cached_base_models = nil
local cached_by_base = {}
local cached_by_label = {}

local function split_effort(str)
  if not str or str == "" then
    return nil, nil
  end
  -- Display form: "Gemini 4 Neon (Medium)"
  local base, eff = str:match("^(.-)%s*%((%a+)%)%s*$")
  if base and eff and EFFORT_ORDER[eff:lower()] then
    return vim.trim(base), eff:lower()
  end
  -- Slug form: "gemini-4-neon-medium"
  local sbase, seff = str:match("^(.+)%-(%a+)$")
  if sbase and seff and EFFORT_ORDER[seff:lower()] then
    return sbase, seff:lower()
  end
  return str, nil
end

local function bin(cfg)
  return detect.find_bin((cfg and cfg.cmd) or "agy")
end

local function read_settings_raw_model()
  local decoded = detect.read_json_cached("~/.gemini/antigravity-cli/settings.json")
  if decoded and type(decoded.model) == "string" and decoded.model ~= "" then
    return decoded.model
  end
  return nil
end

function M.is_available(cfg)
  return bin(cfg) ~= nil
end

function M.status(cfg)
  local path = bin(cfg)
  local auth = detect.check_auth_files({ "~/.gemini/antigravity-cli/settings.json" })
  return {
    available = path ~= nil,
    path = path,
    configured = auth,
    note = auth and "configured" or nil,
  }
end

function M.default_model()
  local raw = read_settings_raw_model()
  if not raw then
    return "agy-default"
  end
  local base = split_effort(raw)
  return base or raw
end

function M.default_effort()
  local raw = read_settings_raw_model()
  if raw then
    local _, eff = split_effort(raw)
    if eff then
      return eff
    end
  end
  return "low"
end

---Clean display name (without embedded "(Medium)" or "-medium" effort suffix).
function M.display_model(cfg)
  local raw = (cfg and cfg.model and cfg.model ~= "") and cfg.model or read_settings_raw_model()
  if not raw then
    return "agy-default"
  end
  local base = split_effort(raw)
  return base or raw
end

function M.list_efforts(cfg)
  local base = M.display_model(cfg)
  local entry = cached_by_base[base] or cached_by_label[base:lower()]
  if entry and #entry.efforts > 0 then
    local out = {}
    for _, e in ipairs(entry.efforts) do
      table.insert(out, {
        id = e,
        label = EFFORT_DESC[e] and (e .. " — " .. EFFORT_DESC[e]) or e,
      })
    end
    return out
  end
  return DEFAULT_EFFORTS
end

function M.list_models(cfg, on_done)
  if cached_base_models and #cached_base_models > 0 then
    vim.schedule(function()
      on_done(nil, cached_base_models)
    end)
    return
  end

  local cmd = bin(cfg) or ((cfg and cfg.cmd) or "agy")
  vim.system({ cmd, "models" }, { text = true, timeout = 15000 }, function(res)
    vim.schedule(function()
      if res.code ~= 0 then
        on_done("failed to fetch models from `agy models`", nil)
        return
      end
      local groups = {}
      local order = {}
      local clean = (res.stdout or ""):gsub("\r[^\n]*\r", "\n"):gsub("\27%[[0-9;]*[A-Za-z]", "")
      for _, line in ipairs(vim.split(clean, "\n", { plain = true })) do
        local id, label = line:match("^%s*([%w%._%-]+)%s+(.+)%s*$")
        if id and label and not id:match("^Fetching") then
          local base_id, eff = split_effort(id)
          local base_lbl = split_effort(vim.trim(label)) or vim.trim(label)
          if not groups[base_id] then
            groups[base_id] = {
              id = base_id,
              display = base_lbl,
              efforts = {},
              ids = {},
            }
            table.insert(order, base_id)
          end
          if eff then
            if not groups[base_id].ids[eff] then
              table.insert(groups[base_id].efforts, eff)
              groups[base_id].ids[eff] = id
            end
          else
            groups[base_id].exact_id = id
          end
        end
      end

      local items = {}
      cached_by_base = {}
      cached_by_label = {}
      for _, base_id in ipairs(order) do
        local g = groups[base_id]
        table.sort(g.efforts, function(a, b)
          return (EFFORT_ORDER[a] or 99) < (EFFORT_ORDER[b] or 99)
        end)
        local eff_hint = #g.efforts > 0 and (" [" .. table.concat(g.efforts, "/") .. "]") or ""
        g.label = string.format("%s — %s%s", g.id, g.display, eff_hint)
        table.insert(items, g)
        cached_by_base[g.id] = g
        cached_by_label[g.display:lower()] = g
      end

      if #items > 0 then
        cached_base_models = items
        on_done(nil, items)
      else
        on_done("no models parsed from `agy models`", nil)
      end
    end)
  end)
end

local function resolve_cli_model(cfg)
  local effort = cfg and cfg.effort
  local raw = cfg and cfg.model
  if not raw or raw == "" then
    -- If user overrode effort while on default model, map settings.json display name to slug
    local settings_raw = read_settings_raw_model()
    if settings_raw and effort and effort ~= "" then
      local base_lbl = split_effort(settings_raw)
      if base_lbl then
        local entry = cached_by_label[base_lbl:lower()]
        if entry and entry.ids[effort] then
          return entry.ids[effort]
        end
        -- Fallback slugification: "Gemini 4 Neon" + "high" -> "gemini-4-neon-high"
        local slug = base_lbl:lower():gsub("%s+", "-") .. "-" .. effort:lower()
        return slug
      end
    end
    return nil
  end

  local base_id = split_effort(raw) or raw
  local entry = cached_by_base[base_id] or cached_by_label[base_id:lower()]
  if entry then
    if effort and entry.ids[effort] then
      return entry.ids[effort]
    end
    if entry.exact_id then
      return entry.exact_id
    end
  end

  if effort and effort ~= "" and raw == base_id then
    return base_id .. "-" .. effort
  end
  return raw
end

function M.complete(prompt_text, cfg, on_done)
  local cmd = bin(cfg) or ((cfg and cfg.cmd) or "agy")
  local args = {
    cmd,
    "--output-format",
    "text",
    "--disable-slash-commands",
  }
  local cli_model = resolve_cli_model(cfg)
  if cli_model and cli_model ~= "" then
    table.insert(args, "--model")
    table.insert(args, cli_model)
  end
  if cfg and cfg.effort and cfg.effort ~= "" then
    table.insert(args, "--effort")
    table.insert(args, cfg.effort)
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
        local msg = (res.stderr and res.stderr ~= "" and res.stderr) or ("agy exited with code " .. tostring(res.code))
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
