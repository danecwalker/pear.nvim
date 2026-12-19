-- Concept A floating picker for pear.nvim (agent, model, effort).
-- Matches the quiet single-pane chat UI: #2e2e2e border, #e4e4e4 title,
-- colored `▎` active row bar, calm footer, live substring filter.
local config = require("pear.config")

local M = {}

local LIST_NS = vim.api.nvim_create_namespace("pear_picker_list")
local INPUT_NS = vim.api.nvim_create_namespace("pear_picker_input")
local INPUT_GROUP = vim.api.nvim_create_augroup("PearPickerInput", { clear = true })
local WIN_GROUP = vim.api.nvim_create_augroup("PearPickerWinClosed", { clear = true })

---@type integer|nil
local list_win, input_win = nil, nil
---@type integer|nil
local list_buf, input_buf = nil, nil
---@type integer|nil
local prev_win = nil
---@type boolean
local closing = false

local state = {
  title = "select",
  subtitle = nil,
  items = {},
  filtered = {},
  selected = 1,
  current_id = nil,
  on_select = nil,
  on_cancel = nil,
}

local function ensure_highlights()
  vim.api.nvim_set_hl(0, "PearDotOk", { fg = "#8cc85f", default = true })
  vim.api.nvim_set_hl(0, "PearUserBar", { fg = "#80a0ff", default = true })
  vim.api.nvim_set_hl(0, "PearPromptSign", { fg = "#80a0ff", bold = true, default = true })
  vim.api.nvim_set_hl(0, "PearMuted", { fg = "#808080", default = true })
  vim.api.nvim_set_hl(0, "PearSubtle", { fg = "#525252", default = true })
  vim.api.nvim_set_hl(0, "PearTitleText", { fg = "#e4e4e4", bold = true, default = true })
  vim.api.nvim_set_hl(0, "PearBorder", { fg = "#2e2e2e", default = true })
  vim.api.nvim_set_hl(0, "PearFooterKey", { fg = "#7a7a7a", default = true })
  vim.api.nvim_set_hl(0, "PearPickerSel", { bg = "#141414", fg = "#eeeeee", default = true })
  vim.api.nvim_set_hl(0, "PearPickerItem", { fg = "#c6c6c6", default = true })
  vim.api.nvim_set_hl(0, "PearPickerMeta", { fg = "#6c6c6c", default = true })
end

local function winhl()
  local scfg = (config.options.ui and config.options.ui.sidecar) or {}
  return scfg.winhl or "Normal:Normal,FloatBorder:PearBorder,FloatTitle:PearTitleText,FloatFooter:PearSubtle"
end

local function calc_layout()
  local max_item_w = 48
  for _, it in ipairs(state.items) do
    local main = tostring(it.display or it.label or it.id or "")
    local meta = it.meta and ("  " .. tostring(it.meta)) or ""
    max_item_w = math.max(max_item_w, vim.fn.strdisplaywidth(main .. meta) + 8)
  end
  local total_w = math.max(52, math.min(vim.o.columns - 8, math.min(78, max_item_w)))
  local body_h = math.max(3, math.min(math.max(3, #state.items), math.min(14, vim.o.lines - 10)))
  local total_h = body_h + 4 -- top border + body + mid border + 1-line input + bottom border
  local row = math.max(0, math.floor((vim.o.lines - total_h) / 2) - 1)
  local col = math.max(0, math.floor((vim.o.columns - total_w) / 2))
  return {
    row = row,
    col = col,
    total_w = total_w,
    inner_w = total_w - 2,
    body_h = body_h,
  }
end

local function title_chunks(inner_w)
  local chunks = {
    { " ● ", "PearDotOk" },
    { state.title, "PearTitleText" },
  }
  if state.subtitle and state.subtitle ~= "" then
    table.insert(chunks, { " · ", "PearSubtle" })
    table.insert(chunks, { state.subtitle, "PearMuted" })
  end
  table.insert(chunks, { " ", "PearTitleText" })

  local right = string.format("%d", #state.filtered)
  if #state.filtered ~= #state.items then
    right = string.format("%d/%d", #state.filtered, #state.items)
  end
  local left_w = 0
  for _, ch in ipairs(chunks) do
    left_w = left_w + vim.fn.strdisplaywidth(ch[1])
  end
  local pad = inner_w - left_w - vim.fn.strdisplaywidth(right) - 2
  if pad >= 2 then
    table.insert(chunks, { string.rep("─", pad), "PearBorder" })
    table.insert(chunks, { " " .. right .. " ", "PearSubtle" })
  end
  return chunks
end

local function footer_chunks()
  return {
    { " ^j/^k ", "PearFooterKey" },
    { "move  ", "PearSubtle" },
    { "↵ ", "PearFooterKey" },
    { "select  ", "PearSubtle" },
    { "^c ", "PearFooterKey" },
    { "close ", "PearSubtle" },
  }
end

local function query_text()
  if not input_buf or not vim.api.nvim_buf_is_valid(input_buf) then
    return ""
  end
  local line = vim.api.nvim_buf_get_lines(input_buf, 0, 1, false)[1] or ""
  return vim.trim(line)
end

local function apply_filter()
  local q = query_text():lower()
  local out = {}
  for _, it in ipairs(state.items) do
    if q == "" then
      table.insert(out, it)
    else
      local hay = (tostring(it.id or "") .. " " .. tostring(it.display or it.label or "") .. " " .. tostring(it.meta or "")):lower()
      if hay:find(q, 1, true) then
        table.insert(out, it)
      end
    end
  end
  state.filtered = out
  if state.selected > #out then
    state.selected = math.max(1, #out)
  elseif state.selected < 1 then
    state.selected = 1
  end
end

local function render_input_decor()
  if not input_buf or not vim.api.nvim_buf_is_valid(input_buf) then
    return
  end
  vim.api.nvim_buf_clear_namespace(input_buf, INPUT_NS, 0, -1)
  vim.api.nvim_buf_set_extmark(input_buf, INPUT_NS, 0, 0, {
    sign_text = "›",
    sign_hl_group = "PearPromptSign",
  })
  local line = vim.api.nvim_buf_get_lines(input_buf, 0, 1, false)[1] or ""
  if line == "" then
    vim.api.nvim_buf_set_extmark(input_buf, INPUT_NS, 0, 0, {
      virt_text = { { "Filter…", "PearSubtle" } },
      virt_text_pos = "overlay",
      priority = 10,
    })
  end
end

local function render_list()
  if not list_buf or not vim.api.nvim_buf_is_valid(list_buf) then
    return
  end
  local lay = calc_layout()
  local lines = {}
  local marks = {}

  if #state.filtered == 0 then
    lines = { " No matches" }
    table.insert(marks, { row = 0, kind = "empty" })
  else
    for i, it in ipairs(state.filtered) do
      local is_cur = state.current_id ~= nil and it.id == state.current_id
      local marker = is_cur and "● " or "  "
      local main = tostring(it.display or it.label or it.id or "")
      local meta = (it.meta and it.meta ~= "") and tostring(it.meta) or nil
      local row_txt = " " .. marker .. main
      table.insert(lines, row_txt)
      table.insert(marks, {
        row = i - 1,
        selected = (i == state.selected),
        current = is_cur,
        meta = meta,
        main_end = #row_txt,
        marker_col = 1,
      })
    end
  end

  vim.bo[list_buf].modifiable = true
  vim.api.nvim_buf_clear_namespace(list_buf, LIST_NS, 0, -1)
  vim.api.nvim_buf_set_lines(list_buf, 0, -1, false, lines)

  for _, m in ipairs(marks) do
    if m.kind == "empty" then
      vim.api.nvim_buf_set_extmark(list_buf, LIST_NS, m.row, 0, {
        end_col = #(lines[1] or ""),
        hl_group = "PearMuted",
      })
    else
      if m.selected then
        vim.api.nvim_buf_set_extmark(list_buf, LIST_NS, m.row, 0, {
          sign_text = "▎",
          sign_hl_group = "PearUserBar",
          line_hl_group = "PearPickerSel",
          priority = 10,
        })
      end
      vim.api.nvim_buf_set_extmark(list_buf, LIST_NS, m.row, 0, {
        end_col = m.main_end,
        hl_group = m.selected and "PearPickerSel" or "PearPickerItem",
        priority = 6,
      })
      if m.current then
        vim.api.nvim_buf_set_extmark(list_buf, LIST_NS, m.row, m.marker_col, {
          end_col = m.marker_col + #"●",
          hl_group = "PearDotOk",
          priority = 11,
        })
      end
      if m.meta then
        vim.api.nvim_buf_set_extmark(list_buf, LIST_NS, m.row, 0, {
          virt_text = { { " " .. m.meta .. " ", "PearPickerMeta" } },
          virt_text_pos = "right_align",
          priority = 8,
        })
      end
    end
  end

  vim.bo[list_buf].modifiable = false

  if list_win and vim.api.nvim_win_is_valid(list_win) then
    pcall(vim.api.nvim_win_set_config, list_win, {
      title = title_chunks(lay.inner_w),
      title_pos = "left",
    })
    local target_row = math.max(1, math.min(#lines, state.selected))
    pcall(vim.api.nvim_win_set_cursor, list_win, { target_row, 0 })
  end

  render_input_decor()
end

function M.is_open()
  return list_win ~= nil and vim.api.nvim_win_is_valid(list_win)
end

local function safe_close(win)
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
end

function M.close(restore_focus)
  if closing then
    return
  end
  closing = true
  pcall(vim.cmd, "stopinsert")
  vim.api.nvim_clear_autocmds({ group = WIN_GROUP })
  vim.api.nvim_clear_autocmds({ group = INPUT_GROUP })
  local lw, iw, pv = list_win, input_win, prev_win
  list_win, input_win, prev_win = nil, nil, nil
  safe_close(iw)
  safe_close(lw)
  if restore_focus ~= false and pv and vim.api.nvim_win_is_valid(pv) then
    pcall(vim.api.nvim_set_current_win, pv)
    if vim.bo[vim.api.nvim_win_get_buf(pv)].filetype == "pear_prompt" then
      vim.cmd("startinsert!")
    end
  end
  closing = false
end

local function move(delta)
  if #state.filtered == 0 then
    return
  end
  state.selected = ((state.selected - 1 + delta) % #state.filtered) + 1
  render_list()
end

local function confirm()
  local choice = state.filtered[state.selected]
  local cb = state.on_select
  M.close(true)
  if choice and cb then
    cb(choice)
  end
end

local function cancel()
  local cb = state.on_cancel
  M.close(true)
  if cb then
    cb()
  end
end

local function setup_keys(buf)
  local function map(modes, lhs, fn)
    vim.keymap.set(modes, lhs, fn, { buffer = buf, silent = true, nowait = true })
  end
  map({ "n", "i" }, "<CR>", confirm)
  map({ "n", "i" }, "<C-c>", cancel)
  map("n", "q", cancel)
  map("n", "<Esc>", cancel)
  map({ "n", "i" }, "<C-j>", function() move(1) end)
  map({ "n", "i" }, "<C-n>", function() move(1) end)
  map({ "n", "i" }, "<Down>", function() move(1) end)
  map({ "n", "i" }, "<C-k>", function() move(-1) end)
  map({ "n", "i" }, "<C-p>", function() move(-1) end)
  map({ "n", "i" }, "<Up>", function() move(-1) end)
end

---Open a Concept A floating picker.
---@param opts { title: string, subtitle?: string, items: table[], current_id?: any, on_select: fun(item: table), on_cancel?: fun() }
function M.open(opts)
  ensure_highlights()
  if M.is_open() then
    M.close(false)
  end

  prev_win = vim.api.nvim_get_current_win()
  state = {
    title = opts.title or "select",
    subtitle = opts.subtitle,
    items = opts.items or {},
    filtered = {},
    selected = 1,
    current_id = opts.current_id,
    on_select = opts.on_select,
    on_cancel = opts.on_cancel,
  }

  list_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[list_buf].buftype = "nofile"
  vim.bo[list_buf].bufhidden = "wipe"
  vim.bo[list_buf].swapfile = false
  vim.bo[list_buf].filetype = "pear_picker"

  input_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[input_buf].buftype = "nofile"
  vim.bo[input_buf].bufhidden = "wipe"
  vim.bo[input_buf].swapfile = false
  vim.bo[input_buf].filetype = "pear_picker_input"
  vim.api.nvim_buf_set_lines(input_buf, 0, -1, false, { "" })

  setup_keys(list_buf)
  setup_keys(input_buf)
  vim.keymap.set("n", "j", function() move(1) end, { buffer = list_buf, silent = true, nowait = true })
  vim.keymap.set("n", "k", function() move(-1) end, { buffer = list_buf, silent = true, nowait = true })

  apply_filter()
  -- Pre-select the active item if present
  if state.current_id ~= nil then
    for i, it in ipairs(state.filtered) do
      if it.id == state.current_id then
        state.selected = i
        break
      end
    end
  end

  local lay = calc_layout()
  local list_b = { "╭", "─", "╮", "│", "┤", "─", "├", "│" }
  local input_b = { "", "", "", "│", "╯", "─", "╰", "│" }

  list_win = vim.api.nvim_open_win(list_buf, false, {
    relative = "editor",
    row = lay.row,
    col = lay.col,
    width = lay.inner_w,
    height = lay.body_h,
    style = "minimal",
    border = list_b,
    title = title_chunks(lay.inner_w),
    title_pos = "left",
    zindex = 60,
  })
  vim.wo[list_win].winhighlight = winhl()
  vim.wo[list_win].signcolumn = "yes:1"
  vim.wo[list_win].wrap = false
  vim.wo[list_win].cursorline = false

  input_win = vim.api.nvim_open_win(input_buf, true, {
    relative = "editor",
    row = lay.row + lay.body_h + 1,
    col = lay.col,
    width = lay.inner_w,
    height = 1,
    style = "minimal",
    border = input_b,
    footer = footer_chunks(),
    footer_pos = "right",
    zindex = 61,
  })
  vim.wo[input_win].winhighlight = winhl()
  vim.wo[input_win].signcolumn = "yes:1"
  vim.wo[input_win].wrap = false
  vim.wo[input_win].cursorline = false

  vim.api.nvim_clear_autocmds({ group = INPUT_GROUP })
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    group = INPUT_GROUP,
    buffer = input_buf,
    callback = function()
      apply_filter()
      render_list()
    end,
  })

  vim.api.nvim_clear_autocmds({ group = WIN_GROUP })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = WIN_GROUP,
    callback = function(ev)
      if closing then
        return
      end
      local closed = tonumber(ev.match)
      if closed == list_win or closed == input_win then
        vim.schedule(function()
          if not closing and (list_win or input_win) then
            M.close(true)
          end
        end)
      end
    end,
  })

  render_list()
  vim.cmd("startinsert!")
end

return M
