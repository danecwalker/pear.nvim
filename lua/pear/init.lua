local config = require("pear.config")
local providers = require("pear.providers")
local picker = require("pear.ui.picker")
local sidecar = require("pear.ui.sidecar")
local state = require("pear.state")

local M = {}

local did_setup = false

local function get_visual_range()
  local mode = vim.fn.mode()
  if mode == "v" or mode == "V" or mode == "\22" then
    local a = vim.fn.line("v")
    local b = vim.fn.line(".")
    return { math.min(a, b), math.max(a, b) }
  end
  return nil
end

local function register_keymaps()
  local km = config.options.keymaps
  if not km or not km.enabled then
    return
  end

  local map = function(modes, lhs, fn, desc)
    if lhs and lhs ~= "" then
      vim.keymap.set(modes, lhs, fn, { silent = true, desc = "pear: " .. desc })
    end
  end

  map({ "n", "x" }, km.sidecar, function()
    M.toggle_sidecar(get_visual_range())
  end, "Toggle floating chat")
  map({ "n", "x" }, km.ask, function()
    M.ask(nil, get_visual_range())
  end, "Ask pear in floating chat")
  map({ "n", "x" }, km.review, function()
    M.review(get_visual_range())
  end, "Review current buffer / selection")
  map("n", km.apply, function()
    M.apply()
  end, "Apply latest suggested patch")
end

---@param opts? table
function M.setup(opts)
  config.setup(opts)
  if config.options.persist ~= false then
    state.apply(config.options, config.options.state_path)
    -- If the persisted provider is no longer available, gracefully fall back to auto.
    if config.options.provider ~= "auto" and not providers.resolve() then
      config.options.provider = "auto"
    end
  end
  sidecar.setup_highlights()
  register_keymaps()
  did_setup = true
end

function M.ensure_setup()
  if not did_setup then
    M.setup()
  end
end

function M.apply()
  M.ensure_setup()
  sidecar.apply_latest()
end

---@param range? integer[]
function M.review(range)
  M.ensure_setup()
  sidecar.ask(
    "Review the attached code for bugs, edge cases, or cleaner improvements.",
    vim.api.nvim_get_current_buf(),
    range
  )
end

---@param range? integer[]
function M.toggle_sidecar(range)
  M.ensure_setup()
  sidecar.toggle(range)
end

---@param question? string
---@param range? integer[]
function M.ask(question, range)
  M.ensure_setup()
  if question and vim.trim(question) ~= "" then
    sidecar.ask(question, vim.api.nvim_get_current_buf(), range)
  else
    sidecar.prompt_user(vim.api.nvim_get_current_buf(), range)
  end
end

function M.refresh_providers()
  M.ensure_setup()
  providers.refresh()
  local found = {}
  for _, st in ipairs(providers.detect_all()) do
    if st.available then
      table.insert(found, st.name)
    end
  end
  vim.notify(
    #found > 0 and ("pear: detected agents — " .. table.concat(found, ", ")) or "pear: no agents detected",
    vim.log.levels.INFO
  )
  sidecar.render()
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
    if config.options.persist ~= false then
      state.save_provider(name, config.options.state_path)
    end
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
  if config.options.persist ~= false then
    state.save_provider_field(adapter.name, "model", pcfg.model, config.options.state_path)
  end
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
  if config.options.persist ~= false then
    state.save_provider_field(adapter.name, "effort", pcfg.effort, config.options.state_path)
  end
  local info = providers.active_info()
  vim.notify(string.format("pear (%s): effort set to %s", adapter.name, (info and info.effort) or "default"), vim.log.levels.INFO)
  sidecar.render()
end

function M.pick_provider()
  M.ensure_setup()
  local active = providers.active_info()
  local items = {}
  for _, st in ipairs(providers.detect_all()) do
    if st.available then
      local adapter = providers.get(st.name)
      local pcfg = config.options.providers[st.name] or {}
      local m = (pcfg.model and pcfg.model ~= "") and pcfg.model
        or (adapter and adapter.default_model and adapter.default_model(pcfg))
        or st.name
      local meta = m
      if not st.configured and st.note then
        meta = m .. " · " .. st.note
      end
      table.insert(items, {
        id = st.name,
        display = st.name,
        meta = meta,
      })
    end
  end
  if #items == 0 then
    vim.notify("pear: no local AI agents available (run :checkhealth pear or :PearRefresh)", vim.log.levels.WARN)
    return
  end
  picker.open({
    title = "agent",
    items = items,
    current_id = active and active.provider or nil,
    on_select = function(choice)
      M.set_provider(choice.id)
    end,
  })
end

function M.pick_model()
  M.ensure_setup()
  local active = providers.active_info()
  vim.notify("pear: loading models…", vim.log.levels.INFO)
  providers.list_models(function(err, raw_items, pname)
    if err then
      vim.notify("pear: " .. err, vim.log.levels.WARN)
      return
    end
    if not raw_items or #raw_items == 0 then
      vim.notify("pear: no models reported for " .. tostring(pname), vim.log.levels.INFO)
      return
    end
    local items = {}
    for _, it in ipairs(raw_items) do
      local disp = it.display or it.id
      local meta = nil
      if type(it.efforts) == "table" and #it.efforts > 0 then
        meta = table.concat(it.efforts, "/")
      elseif it.label and it.label ~= it.id then
        local tail = it.label:match("%s—%s(.+)$") or it.label:match("%((.+)%)$")
        if tail and tail ~= disp then
          meta = tail
        end
      end
      table.insert(items, {
        id = it.id,
        display = disp,
        meta = meta,
      })
    end
    picker.open({
      title = "model",
      subtitle = pname,
      items = items,
      current_id = active and active.model or nil,
      on_select = function(choice)
        M.set_model(choice.id)
      end,
    })
  end)
end

function M.pick_effort()
  M.ensure_setup()
  local active = providers.active_info()
  local raw_items, pname = providers.list_efforts()
  if not raw_items or #raw_items == 0 then
    vim.notify("pear: " .. tostring(pname or "provider") .. " does not expose effort levels", vim.log.levels.INFO)
    return
  end
  local items = {}
  for _, it in ipairs(raw_items) do
    local meta = nil
    if it.label and it.label ~= it.id then
      meta = it.label:match("%s—%s(.+)$")
    end
    table.insert(items, {
      id = it.id,
      display = it.id,
      meta = meta,
    })
  end
  picker.open({
    title = "effort",
    subtitle = pname,
    items = items,
    current_id = active and (active.effort or active.raw_effort) or nil,
    on_select = function(choice)
      M.set_effort(choice.id)
    end,
  })
end

---Structured status parts for lualine / custom statuslines.
---@return { model: string, effort: string|nil, state: string|nil }
function M.status_parts()
  local info = providers.active_info()
  if not info then
    return { model = "offline", effort = nil, state = nil }
  end
  return {
    model = info.model,
    effort = info.effort,
    state = sidecar.is_busy() and "thinking…" or nil,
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
