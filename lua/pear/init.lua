local config = require("pear.config")
local providers = require("pear.providers")
local watcher = require("pear.watcher")
local whisper = require("pear.ui.whisper")
local sidecar = require("pear.ui.sidecar")

local M = {}

local did_setup = false

local function register_keymaps()
  local km = config.options.keymaps
  if not km or not km.enabled then
    return
  end

  local map = function(lhs, fn, desc)
    if lhs and lhs ~= "" then
      vim.keymap.set("n", lhs, fn, { silent = true, desc = "pear: " .. desc })
    end
  end

  map(km.peek, function()
    M.peek()
  end, "Peek ambient whisper")
  map(km.apply, function()
    M.apply()
  end, "Apply suggested patch")
  map(km.dismiss, function()
    M.dismiss()
  end, "Dismiss ambient whisper")
  map(km.sidecar, function()
    M.toggle_sidecar()
  end, "Toggle Sidecar split")
  map(km.review, function()
    M.review()
  end, "Review current buffer now")
  map(km.ask, function()
    M.ask()
  end, "Ask pear in Sidecar")
  map(km.toggle_mode, function()
    M.toggle_mode()
  end, "Toggle watching/quiet mode")
end

---@param opts? table
function M.setup(opts)
  config.setup(opts)
  whisper.setup_highlights()
  watcher.attach()
  register_keymaps()
  did_setup = true
end

function M.ensure_setup()
  if not did_setup then
    M.setup()
  end
end

function M.peek()
  M.ensure_setup()
  whisper.peek(vim.api.nvim_get_current_buf(), function(bufnr, sug)
    sidecar.escalate(bufnr, sug)
  end)
end

function M.apply()
  M.ensure_setup()
  whisper.apply(vim.api.nvim_get_current_buf())
end

function M.dismiss()
  M.ensure_setup()
  whisper.clear(vim.api.nvim_get_current_buf())
end

function M.review()
  M.ensure_setup()
  watcher.review(vim.api.nvim_get_current_buf(), true)
end

function M.toggle_sidecar()
  M.ensure_setup()
  sidecar.toggle()
end

---@param question? string
function M.ask(question)
  M.ensure_setup()
  if question and vim.trim(question) ~= "" then
    sidecar.ask(question, vim.api.nvim_get_current_buf())
  else
    sidecar.prompt_user(vim.api.nvim_get_current_buf())
  end
end

---@param mode "watching"|"quiet"
function M.set_mode(mode)
  M.ensure_setup()
  config.options.mode = mode
  if mode == "quiet" then
    watcher.cancel()
  end
  vim.notify("pear: mode set to " .. mode, vim.log.levels.INFO)
end

function M.toggle_mode()
  M.ensure_setup()
  local next_mode = (config.options.mode == "watching") and "quiet" or "watching"
  M.set_mode(next_mode)
end

---@param name? string
function M.set_provider(name)
  M.ensure_setup()
  if not name or vim.trim(name) == "" then
    M.pick_provider()
    return
  end
  config.options.provider = name
  local adapter, err = providers.resolve()
  if adapter then
    local info = providers.active_info()
    vim.notify("pear: switched to " .. (info and info.short or adapter.name) .. " (" .. adapter.name .. ")", vim.log.levels.INFO)
    sidecar.render()
  else
    vim.notify("pear: " .. tostring(err), vim.log.levels.WARN)
  end
end

---@param model? string
function M.set_model(model)
  M.ensure_setup()
  if not model or vim.trim(model) == "" then
    M.pick_model()
    return
  end
  local adapter, err = providers.resolve()
  if not adapter then
    vim.notify("pear: " .. tostring(err), vim.log.levels.WARN)
    return
  end
  local pcfg = config.options.providers[adapter.name]
  if not pcfg then
    pcfg = {}
    config.options.providers[adapter.name] = pcfg
  end
  pcfg.model = (model ~= "default") and model or nil
  local info = providers.active_info()
  vim.notify(string.format("pear (%s): model set to %s", adapter.name, info and info.model or "default"), vim.log.levels.INFO)
  sidecar.render()
end

---@param effort? string
function M.set_effort(effort)
  M.ensure_setup()
  if not effort or vim.trim(effort) == "" then
    M.pick_effort()
    return
  end
  local adapter, err = providers.resolve()
  if not adapter then
    vim.notify("pear: " .. tostring(err), vim.log.levels.WARN)
    return
  end
  local pcfg = config.options.providers[adapter.name]
  if not pcfg then
    pcfg = {}
    config.options.providers[adapter.name] = pcfg
  end
  pcfg.effort = (effort ~= "default") and effort or nil
  local info = providers.active_info()
  vim.notify(string.format("pear (%s): effort set to %s", adapter.name, (info and info.effort) or "default"), vim.log.levels.INFO)
  sidecar.render()
end

function M.pick_provider()
  M.ensure_setup()
  local items = {}
  for _, name in ipairs(providers.list_names()) do
    local adapter = providers.get(name)
    local pcfg = config.options.providers[name] or {}
    if adapter and adapter.is_available(pcfg) then
      local m = (pcfg.model and pcfg.model ~= "") and pcfg.model or (adapter.default_model and adapter.default_model(pcfg)) or name
      table.insert(items, { id = name, label = string.format("%s — %s (%s)", name, adapter.label, m) })
    end
  end
  if #items == 0 then
    vim.notify("pear: no local AI CLIs available", vim.log.levels.WARN)
    return
  end
  vim.ui.select(items, {
    prompt = "🍐 Select pear agent:",
    format_item = function(item)
      return item.label
    end,
  }, function(choice)
    if choice then
      M.set_provider(choice.id)
    end
  end)
end

function M.pick_model()
  M.ensure_setup()
  vim.notify("pear: loading models…", vim.log.levels.INFO)
  providers.list_models(function(err, items, pname)
    if err then
      vim.notify("pear: " .. err, vim.log.levels.WARN)
      return
    end
    if not items or #items == 0 then
      vim.notify("pear: no models reported for " .. tostring(pname), vim.log.levels.INFO)
      return
    end
    vim.ui.select(items, {
      prompt = string.format("🍐 Select model (%s):", pname or "ai"),
      format_item = function(item)
        return item.label or item.id
      end,
    }, function(choice)
      if choice then
        M.set_model(choice.id)
      end
    end)
  end)
end

function M.pick_effort()
  M.ensure_setup()
  local items, pname = providers.list_efforts()
  if not items or #items == 0 then
    vim.notify("pear: " .. tostring(pname or "provider") .. " does not expose effort levels", vim.log.levels.INFO)
    return
  end
  vim.ui.select(items, {
    prompt = string.format("🍐 Select reasoning effort (%s):", pname or "ai"),
    format_item = function(item)
      return item.label or item.id
    end,
  }, function(choice)
    if choice then
      M.set_effort(choice.id)
    end
  end)
end

---Structured status parts for lualine / custom statuslines.
---@return { model: string, effort: string|nil, state: string|nil }
function M.status_parts()
  local info = providers.active_info()
  if not info then
    return { model = "offline", effort = nil, state = nil }
  end
  local st = nil
  if config.options.mode == "quiet" then
    st = "quiet"
  elseif watcher.is_thinking() then
    st = "thinking…"
  elseif whisper.get(vim.api.nvim_get_current_buf()) then
    st = "1 hint"
  end
  return {
    model = info.model,
    effort = info.effort,
    state = st,
  }
end

---Compact statusline string (plain text, no cdot).
---@return string
function M.status()
  local p = M.status_parts()
  local out = "🍐 " .. p.model
  if p.effort then
    out = out .. " " .. p.effort
  end
  if p.state then
    out = out .. " " .. p.state
  end
  return out
end

return M
