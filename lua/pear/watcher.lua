local config = require("pear.config")
local context = require("pear.context")
local prompt = require("pear.prompt")
local providers = require("pear.providers")
local whisper = require("pear.ui.whisper")

local M = {}

local uv = vim.uv or vim.loop
local timer = nil
local inflight = nil
local is_thinking = false
---@type table<integer, integer>  bufnr -> last reviewed changedtick
local last_tick = {}

local function is_ignored(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return true
  end
  if vim.bo[bufnr].buftype ~= "" then
    return true
  end
  local ft = vim.bo[bufnr].filetype
  for _, ig in ipairs(config.options.trigger.ignore_filetypes or {}) do
    if ft == ig then
      return true
    end
  end
  if vim.api.nvim_buf_line_count(bufnr) < (config.options.trigger.min_lines or 3) then
    return true
  end
  return false
end

function M.cancel()
  if timer then
    timer:stop()
  end
  if inflight then
    inflight.cancel()
    inflight = nil
  end
  is_thinking = false
end

function M.is_thinking()
  return is_thinking
end

---Run a whisper review for `bufnr` right now.
---@param bufnr? integer
---@param force? boolean
function M.review(bufnr, force)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if is_ignored(bufnr) then
    return
  end

  local tick = vim.api.nvim_buf_get_changedtick(bufnr)
  if not force and last_tick[bufnr] == tick then
    return
  end

  local adapter = providers.resolve()
  if not adapter then
    if force then
      vim.notify("pear: no local AI CLI detected (run :checkhealth pear)", vim.log.levels.WARN)
    end
    return
  end

  local ctx = context.collect(bufnr, {
    max_context_lines = config.options.trigger.max_context_lines,
    include_diagnostics = config.options.trigger.include_diagnostics,
    include_git_diff = config.options.trigger.include_git_diff,
  })
  if not ctx then
    return
  end

  M.cancel()
  last_tick[bufnr] = tick
  is_thinking = true

  local p = prompt.build_whisper(ctx)
  inflight = providers.complete(p, function(err, raw)
    inflight = nil
    is_thinking = false

    if err == "cancelled" then
      return
    end
    if err then
      if force then
        vim.notify("pear (" .. adapter.name .. "): " .. err, vim.log.levels.WARN)
      end
      return
    end

    -- Skip if buffer was edited while waiting
    if not vim.api.nvim_buf_is_valid(bufnr) then
      return
    end
    if not force and vim.api.nvim_buf_get_changedtick(bufnr) ~= tick then
      return
    end

    local parsed, perr = prompt.parse_whisper(raw or "")
    if perr or not parsed then
      if force then
        vim.notify("pear: could not parse whisper response (" .. tostring(perr) .. ")", vim.log.levels.DEBUG)
      end
      return
    end

    if parsed.noop then
      whisper.clear(bufnr)
      if force then
        vim.notify("pear: looks clean ✓", vim.log.levels.INFO)
      end
      return
    end

    parsed.provider = adapter.name
    whisper.show(bufnr, parsed)
  end)
end

---@param bufnr integer
function M.schedule(bufnr)
  if config.options.mode ~= "watching" then
    return
  end
  if is_ignored(bufnr) then
    return
  end

  if not timer then
    timer = uv.new_timer()
  end
  timer:stop()

  local delay = config.options.trigger.debounce_ms or 1200
  timer:start(delay, 0, vim.schedule_wrap(function()
    if vim.api.nvim_get_current_buf() == bufnr then
      M.review(bufnr, false)
    end
  end))
end

function M.attach()
  local group = vim.api.nvim_create_augroup("PearWatcher", { clear = true })
  local events = config.options.trigger.events or { "InsertLeave", "CursorHold", "BufWritePost" }

  vim.api.nvim_create_autocmd(events, {
    group = group,
    callback = function(args)
      M.schedule(args.buf)
    end,
  })

  vim.api.nvim_create_autocmd("InsertEnter", {
    group = group,
    callback = function()
      M.cancel()
    end,
  })

  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    callback = function(args)
      last_tick[args.buf] = nil
      whisper.clear(args.buf)
    end,
  })
end

return M
