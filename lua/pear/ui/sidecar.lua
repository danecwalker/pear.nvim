local config = require("pear.config")
local context = require("pear.context")
local prompt = require("pear.prompt")
local providers = require("pear.providers")
local whisper = require("pear.ui.whisper")

local M = {}

local SIDECAR_NS = vim.api.nvim_create_namespace("pear_sidecar")

---@type integer|nil
local side_win = nil
---@type integer|nil
local side_buf = nil
---@type integer|nil
local source_buf = nil
---@type table[]
local history = {}
---@type table|nil
local latest_patch = nil
---@type boolean
local busy = false
---@type { cancel: fun() }|nil
local inflight = nil

local function calc_width()
  local w = config.options.ui.sidecar.width or 0.35
  if w > 0 and w < 1 then
    return math.max(32, math.floor(vim.o.columns * w))
  end
  return math.max(32, math.floor(w))
end

local function update_winbar()
  if not side_win or not vim.api.nvim_win_is_valid(side_win) then
    return
  end
  local info = providers.active_info()
  local status = busy and "thinking…" or config.options.mode
  if not info then
    vim.wo[side_win].winbar = string.format(" 🍐 offline %s ", status)
    return
  end
  local effort_seg = info.effort and (" %#PearStatusEffort#" .. info.effort .. "%*") or ""
  vim.wo[side_win].winbar = string.format(" 🍐 %s%s (%s) %s ", info.model, effort_seg, info.provider, status)
end

function M.render()
  if not side_buf or not vim.api.nvim_buf_is_valid(side_buf) then
    return
  end

  local info = providers.active_info()
  local model_str = info and info.model or "none"
  local effort_str = (info and (info.effort or info.raw_effort)) or "default"
  local agent_str = info and info.provider or "offline"

  local meta_line = string.format("%s %s  (%s)", model_str, effort_str, agent_str)
  local lines = {
    "# 🍐 pear.nvim — Sidecar",
    "",
    meta_line,
    "> Keys: `[i]` Ask  `[a]` Apply  `[r]` Review  `[m]` Model  `[e]` Effort  `[p]` Agent  `[c]` Clear  `[q]` Close",
    "",
  }

  if source_buf and vim.api.nvim_buf_is_valid(source_buf) then
    local name = vim.api.nvim_buf_get_name(source_buf)
    local rel = name ~= "" and vim.fn.fnamemodify(name, ":.") or "[No Name]"
    table.insert(lines, string.format("_Watching:_ `%s`", rel))
    table.insert(lines, "")
  end

  local diff_blocks = {} -- { base_row, diff_lines, diff_hls }

  if #history == 0 then
    table.insert(lines, "_No messages yet. Press `i` to ask pear or `r` to review the current buffer._")
  else
    for _, msg in ipairs(history) do
      if msg.role == "user" then
        table.insert(lines, "### You")
      else
        table.insert(lines, string.format("### 🍐 pear (%s)", msg.provider or "ai"))
      end
      table.insert(lines, "")
      for _, l in ipairs(vim.split(msg.text or "", "\n", { plain = true })) do
        table.insert(lines, l)
      end
      if msg.patch and type(msg.patch.lines) == "table" then
        local dlines, dhls = msg.diff_lines, msg.diff_hls
        if not dlines and source_buf and vim.api.nvim_buf_is_valid(source_buf) then
          dlines, dhls = whisper.build_real_diff(source_buf, msg.patch)
          msg.diff_lines = dlines
          msg.diff_hls = dhls
        end
        if dlines and #dlines > 0 then
          table.insert(lines, "")
          table.insert(lines, string.format("_Suggested patch (L%d–L%d) — press `a` to apply:_", msg.patch.start_line, msg.patch.end_line))
          local base_row = #lines
          for _, dl in ipairs(dlines) do
            table.insert(lines, dl)
          end
          table.insert(diff_blocks, { base_row = base_row, lines = dlines, hls = dhls or {} })
        end
      end
      table.insert(lines, "")
      table.insert(lines, "---")
      table.insert(lines, "")
    end
  end

  if busy then
    table.insert(lines, "_🍐 pear is thinking…_")
  end

  vim.bo[side_buf].modifiable = true
  vim.api.nvim_buf_clear_namespace(side_buf, SIDECAR_NS, 0, -1)
  vim.api.nvim_buf_set_lines(side_buf, 0, -1, false, lines)
  -- Subtle highlight on effort + agent in the Sidecar meta line (row 2, 0-based)
  local effort_start = #model_str + 1
  vim.api.nvim_buf_set_extmark(side_buf, SIDECAR_NS, 2, effort_start, {
    end_col = #meta_line,
    hl_group = "PearStatusEffort",
  })
  for _, blk in ipairs(diff_blocks) do
    whisper.apply_diff_highlights(side_buf, SIDECAR_NS, blk.base_row, blk.lines, blk.hls)
  end
  vim.bo[side_buf].modifiable = false

  update_winbar()

  if side_win and vim.api.nvim_win_is_valid(side_win) then
    local last = vim.api.nvim_buf_line_count(side_buf)
    pcall(vim.api.nvim_win_set_cursor, side_win, { last, 0 })
  end
end

function M.is_open()
  return side_win ~= nil and vim.api.nvim_win_is_valid(side_win)
end

function M.close()
  if inflight then
    inflight.cancel()
    inflight = nil
    busy = false
  end
  if side_win and vim.api.nvim_win_is_valid(side_win) then
    vim.api.nvim_win_close(side_win, true)
  end
  side_win = nil
end

---@param target_buf? integer
function M.open(target_buf)
  local cur = vim.api.nvim_get_current_buf()
  if target_buf and vim.api.nvim_buf_is_valid(target_buf) then
    source_buf = target_buf
  elseif cur ~= side_buf and vim.bo[cur].buftype == "" then
    source_buf = cur
  end

  if M.is_open() then
    vim.api.nvim_set_current_win(side_win)
    M.render()
    return
  end

  if not side_buf or not vim.api.nvim_buf_is_valid(side_buf) then
    side_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[side_buf].buftype = "nofile"
    vim.bo[side_buf].bufhidden = "hide"
    vim.bo[side_buf].swapfile = false
    vim.bo[side_buf].filetype = "markdown"
    pcall(vim.api.nvim_buf_set_name, side_buf, "pear://sidecar")

    local kopts = { buffer = side_buf, silent = true, nowait = true }
    vim.keymap.set("n", "q", M.close, kopts)
    vim.keymap.set("n", "i", function()
      M.prompt_user()
    end, kopts)
    vim.keymap.set("n", "<CR>", function()
      M.prompt_user()
    end, kopts)
    vim.keymap.set("n", "a", function()
      M.apply_latest()
    end, kopts)
    vim.keymap.set("n", "r", function()
      M.ask("Review the code around my cursor for bugs, edge cases, or cleaner improvements.")
    end, kopts)
    vim.keymap.set("n", "c", function()
      history = {}
      latest_patch = nil
      M.render()
    end, kopts)
    vim.keymap.set("n", "m", function()
      require("pear").pick_model()
    end, kopts)
    vim.keymap.set("n", "e", function()
      require("pear").pick_effort()
    end, kopts)
    vim.keymap.set("n", "p", function()
      require("pear").pick_provider()
    end, kopts)
  end

  local pos = (config.options.ui.sidecar.position == "left") and "topleft vsplit" or "botright vsplit"
  vim.cmd(pos)
  side_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(side_win, side_buf)
  vim.api.nvim_win_set_width(side_win, calc_width())
  vim.wo[side_win].winfixwidth = true
  vim.wo[side_win].number = false
  vim.wo[side_win].relativenumber = false
  vim.wo[side_win].signcolumn = "no"
  vim.wo[side_win].wrap = config.options.ui.sidecar.wrap ~= false
  vim.wo[side_win].linebreak = true

  M.render()
end

function M.toggle()
  if M.is_open() then
    M.close()
  else
    M.open()
  end
end

---Push a whisper suggestion into the Sidecar feed and open the split.
---@param bufnr integer
---@param suggestion table
function M.escalate(bufnr, suggestion)
  source_buf = bufnr
  local dlines, dhls = nil, nil
  if suggestion.replace and vim.api.nvim_buf_is_valid(bufnr) then
    dlines, dhls = whisper.build_real_diff(bufnr, suggestion.replace)
  end
  table.insert(history, {
    role = "pear",
    provider = suggestion.provider,
    text = string.format("**%s** (L%d)\n\n%s", suggestion.summary or "Note", suggestion.line or 1, suggestion.explanation or ""),
    patch = suggestion.replace,
    diff_lines = dlines,
    diff_hls = dhls,
  })
  if suggestion.replace then
    latest_patch = suggestion.replace
  end
  M.open(bufnr)
end

function M.apply_latest()
  if not latest_patch then
    vim.notify("pear: no suggested patch in Sidecar", vim.log.levels.INFO)
    return false
  end
  if not source_buf or not vim.api.nvim_buf_is_valid(source_buf) then
    vim.notify("pear: source buffer is no longer open", vim.log.levels.WARN)
    return false
  end
  local ok, err = whisper.apply_patch(source_buf, latest_patch)
  if not ok then
    vim.notify("pear: " .. tostring(err), vim.log.levels.ERROR)
    return false
  end
  whisper.clear(source_buf)
  latest_patch = nil
  table.insert(history, {
    role = "pear",
    provider = "local",
    text = "✓ Patch applied to buffer.",
  })
  M.render()
  return true
end

---@param question string
---@param target_buf? integer
function M.ask(question, target_buf)
  if not question or vim.trim(question) == "" then
    return
  end
  M.open(target_buf)

  if inflight then
    inflight.cancel()
    inflight = nil
  end

  local ctx = source_buf and context.collect(source_buf, {
    max_context_lines = config.options.trigger.max_context_lines,
    include_diagnostics = config.options.trigger.include_diagnostics,
    include_git_diff = config.options.trigger.include_git_diff,
  })

  if not ctx then
    vim.notify("pear: no active code buffer to attach", vim.log.levels.WARN)
    return
  end

  local full_prompt = prompt.build_sidecar(ctx, history, question)
  table.insert(history, { role = "user", text = question })
  busy = true
  M.render()

  local adapter = providers.resolve()
  local pname = adapter and adapter.name or "ai"

  inflight = providers.complete(full_prompt, function(err, raw)
    inflight = nil
    busy = false
    if err == "cancelled" then
      M.render()
      return
    end
    if err then
      table.insert(history, { role = "pear", provider = pname, text = "_Error:_ " .. err })
      M.render()
      return
    end

    local cleaned, patch = prompt.parse_sidecar(raw or "")
    local dlines, dhls = nil, nil
    if patch then
      latest_patch = patch
      if source_buf and vim.api.nvim_buf_is_valid(source_buf) then
        dlines, dhls = whisper.build_real_diff(source_buf, patch)
      end
    end
    table.insert(history, {
      role = "pear",
      provider = pname,
      text = cleaned ~= "" and cleaned or "(empty response)",
      patch = patch,
      diff_lines = dlines,
      diff_hls = dhls,
    })
    M.render()
  end)
end

---@param target_buf? integer
function M.prompt_user(target_buf)
  vim.ui.input({ prompt = "🍐 Ask pear: " }, function(input)
    if input and vim.trim(input) ~= "" then
      M.ask(input, target_buf)
    end
  end)
end

return M
