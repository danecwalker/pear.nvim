local config = require("pear.config")
local detect = require("pear.providers.detect")

local M = {}

local ADAPTERS = {
  claude = "pear.providers.claude",
  codex = "pear.providers.codex",
  agy = "pear.providers.agy",
  opencode = "pear.providers.opencode",
  grok = "pear.providers.grok",
  copilot = "pear.providers.copilot",
  gemini = "pear.providers.gemini",
  ollama = "pear.providers.ollama",
}

local DEFAULT_ORDER = { "claude", "codex", "agy", "opencode", "grok", "copilot", "gemini", "ollama" }

---@param name string
---@return table|nil
function M.get(name)
  local mod = ADAPTERS[name]
  if not mod then
    return nil
  end
  return require(mod)
end

---@return string[]
function M.list_names()
  return vim.deepcopy(DEFAULT_ORDER)
end

---Re-scan local binaries, auth files, and endpoints.
function M.refresh()
  detect.refresh()
  local ollama = M.get("ollama")
  if ollama and ollama.refresh then
    ollama.refresh(config.options.providers.ollama)
  end
end

---Return structured detection status for every known agent.
---@return table[]
function M.detect_all()
  local out = {}
  local order = config.options.provider_order or DEFAULT_ORDER
  local seen = {}
  local combined = {}
  for _, n in ipairs(order) do
    if ADAPTERS[n] and not seen[n] then
      seen[n] = true
      table.insert(combined, n)
    end
  end
  for _, n in ipairs(DEFAULT_ORDER) do
    if not seen[n] then
      seen[n] = true
      table.insert(combined, n)
    end
  end

  for _, name in ipairs(combined) do
    local adapter = M.get(name)
    local pcfg = config.options.providers[name] or {}
    if adapter then
      local st
      if adapter.status then
        st = adapter.status(pcfg)
      else
        local ok = adapter.is_available(pcfg)
        st = { available = ok, path = ok and detect.find_bin(pcfg.cmd or name) or nil, configured = ok }
      end
      table.insert(out, {
        name = name,
        label = adapter.label or name,
        available = st.available == true,
        path = st.path,
        configured = st.configured ~= false,
        note = st.note,
      })
    end
  end
  return out
end

---Resolve the active provider adapter based on config (`provider = "auto"` or explicit).
---@return table|nil, string|nil
function M.resolve()
  local opts = config.options
  if opts.provider and opts.provider ~= "auto" then
    local adapter = M.get(opts.provider)
    if not adapter then
      return nil, "Unknown pear provider: " .. tostring(opts.provider)
    end
    local pcfg = opts.providers[opts.provider] or {}
    if not adapter.is_available(pcfg) then
      return nil, string.format("Provider '%s' is not available on this machine", opts.provider)
    end
    return adapter, nil
  end

  for _, name in ipairs(opts.provider_order or DEFAULT_ORDER) do
    local adapter = M.get(name)
    local pcfg = opts.providers[name] or {}
    if adapter and adapter.is_available(pcfg) then
      return adapter, nil
    end
  end

  return nil, "No local AI CLI found (checked: " .. table.concat(opts.provider_order or DEFAULT_ORDER, ", ") .. ")"
end

---Return resolved display info for the active provider, model, and effort.
---@return { provider: string, model: string, effort: string|nil, raw_effort: string|nil, short: string }|nil
function M.active_info()
  local adapter = M.resolve()
  if not adapter then
    return nil
  end
  local pcfg = config.options.providers[adapter.name] or {}
  local model = (adapter.display_model and adapter.display_model(pcfg))
    or ((pcfg.model and pcfg.model ~= "") and pcfg.model)
    or (adapter.default_model and adapter.default_model(pcfg))
    or adapter.name
  local effort = (pcfg.effort and pcfg.effort ~= "") and pcfg.effort
    or (adapter.default_effort and adapter.default_effort(pcfg))
    or nil

  -- Avoid duplicating effort if the model name already encodes it (e.g. "Gemini 4 Neon (Medium)")
  local show_effort = false
  local short = model
  if effort then
    local lower_m = model:lower()
    local lower_e = effort:lower()
    if not lower_m:find("%(" .. lower_e .. "%)", 1) and not lower_m:match("%-" .. lower_e .. "$") then
      show_effort = true
      short = string.format("%s %s", model, effort)
    end
  end

  return {
    provider = adapter.name,
    model = model,
    effort = show_effort and effort or nil,
    raw_effort = effort,
    short = short,
  }
end

---List available models for the active provider asynchronously.
---@param on_done fun(err: string|nil, items: table[]|nil, provider_name: string|nil)
function M.list_models(on_done)
  local adapter, err = M.resolve()
  if not adapter then
    vim.schedule(function()
      on_done(err, nil, nil)
    end)
    return
  end
  local pcfg = config.options.providers[adapter.name] or {}
  if adapter.list_models then
    adapter.list_models(pcfg, function(lerr, items)
      on_done(lerr, items, adapter.name)
    end)
  else
    vim.schedule(function()
      on_done(nil, {}, adapter.name)
    end)
  end
end

---List valid effort levels for the active provider/model.
---@return table[], string|nil
function M.list_efforts()
  local adapter = M.resolve()
  if not adapter then
    return {}, nil
  end
  local pcfg = config.options.providers[adapter.name] or {}
  if adapter.list_efforts then
    return adapter.list_efforts(pcfg), adapter.name
  end
  return {}, adapter.name
end

---Invoke the active provider asynchronously. Returns a cancel handle.
---@param prompt_text string
---@param on_done fun(err: string|nil, text: string|nil)
---@param on_chunk? fun(full_or_delta: string)
---@return { cancel: fun() }|nil
function M.complete(prompt_text, on_done, on_chunk)
  local adapter, err = M.resolve()
  if not adapter then
    vim.schedule(function()
      on_done(err, nil)
    end)
    return nil
  end
  local pcfg = config.options.providers[adapter.name] or {}
  return adapter.complete(prompt_text, pcfg, on_done, on_chunk)
end

return M
