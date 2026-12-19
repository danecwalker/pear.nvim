-- Concept A — Quiet Single-Pane floating chat UI for pear.nvim.
-- Clean centered rounded float blending with the editor background:
--   ╭─ ● pear · src/http.zig:12–17 ──────────────────────── sonnet low ─╮
--   │ ▎ any edge case in parseHeader?                                   │
--   │ ▎ Two small things: val keeps leading whitespace...               │
--   │   src/http.zig · L13–15                                  ^a apply │
--   │   ...                                                             │
--   ├───────────────────────────────────────────────────────────────────┤
--   │ › Follow up…                                              ↵ send  │
--   ╰───────────────────────────────── ^j newline  ^o preview  ^c close ╯
local config = require("pear.config")
local context = require("pear.context")
local patch_util = require("pear.patch")
local prompt = require("pear.prompt")
local providers = require("pear.providers")

local M = {}

local CHAT_NS = vim.api.nvim_create_namespace("pear_sidecar")
local PROMPT_NS = vim.api.nvim_create_namespace("pear_prompt")
local PREVIEW_NS = vim.api.nvim_create_namespace("pear_preview")
local RESIZE_GROUP = vim.api.nvim_create_augroup("PearFloatResize", { clear = true })
local WIN_CLOSE_GROUP = vim.api.nvim_create_augroup("PearFloatWinClosed", { clear = true })
local PROMPT_GROUP = vim.api.nvim_create_augroup("PearPromptPlaceholder", { clear = true })

function M.setup_highlights()
  vim.api.nvim_set_hl(0, "PearDotOk", { fg = "#8cc85f", default = true })
  vim.api.nvim_set_hl(0, "PearDotBusy", { fg = "#e3c78a", default = true })
  vim.api.nvim_set_hl(0, "PearUserBar", { fg = "#80a0ff", default = true })
  vim.api.nvim_set_hl(0, "PearAgentBar", { fg = "#8cc85f", default = true })
  vim.api.nvim_set_hl(0, "PearPromptSign", { fg = "#80a0ff", bold = true, default = true })
  vim.api.nvim_set_hl(0, "PearMuted", { fg = "#808080", default = true })
  vim.api.nvim_set_hl(0, "PearSubtle", { fg = "#525252", default = true })
  vim.api.nvim_set_hl(0, "PearTitleText", { fg = "#e4e4e4", bold = true, default = true })
  vim.api.nvim_set_hl(0, "PearBody", { fg = "#c6c6c6", default = true })
  vim.api.nvim_set_hl(0, "PearUserBody", { fg = "#e4e4e4", default = true })
  vim.api.nvim_set_hl(0, "PearBold", { fg = "#eeeeee", bold = true, default = true })
  vim.api.nvim_set_hl(0, "PearCode", { fg = "#79dac8", bg = "#141414", default = true })
  vim.api.nvim_set_hl(0, "PearBullet", { fg = "#6c6c6c", default = true })
  vim.api.nvim_set_hl(0, "PearBorder", { fg = "#2e2e2e", default = true })
  vim.api.nvim_set_hl(0, "PearFooterKey", { fg = "#7a7a7a", default = true })
  vim.api.nvim_set_hl(0, "PearDiffHeader", { fg = "#808080", default = true })
  vim.api.nvim_set_hl(0, "PearDiffApply", { fg = "#8cc85f", default = true })
  vim.api.nvim_set_hl(0, "PearDiffAdd", { link = "DiffAdd", default = true })
  vim.api.nvim_set_hl(0, "PearDiffDelete", { link = "DiffDelete", default = true })
  vim.api.nvim_set_hl(0, "PearDiffContext", { fg = "#666666", default = true })
  vim.api.nvim_set_hl(0, "PearDiffAddSign", { fg = "#8cc85f", default = true })
  vim.api.nvim_set_hl(0, "PearDiffDelSign", { fg = "#ff5454", default = true })
  vim.api.nvim_set_hl(0, "PearStatusEffort", { fg = "#6c6c6c", default = true })
end

---@type integer|nil
local chat_win, prompt_win, preview_win = nil, nil, nil
---@type integer|nil
local chat_buf, prompt_buf, preview_buf = nil, nil, nil
---@type integer|nil
local source_buf, source_win = nil, nil
---@type integer[]|nil
local source_range = nil
---@type table|nil
local last_ctx = nil

---@type table[]
local history = {}
---@type string[]
local sent_prompts = {}
---@type integer|nil
local prompt_hist_idx = nil
---@type string
local prompt_draft = ""
---@type table|nil
local latest_patch = nil
---@type integer
local patch_seq = 0
---@type boolean
local busy = false
---@type string
local stream_text = ""
---@type string|nil
local stream_provider = nil
---@type boolean
local stream_dirty = false
---@type boolean
local stream_timer_active = false
---@type integer
local request_seq = 0
---@type boolean
local closing = false
---@type { cancel: fun() }|nil
local inflight = nil
---@type boolean|nil
local preview_override = nil
---@type integer
local current_prompt_h = 1

function M.is_busy()
  return busy
end

local function scfg()
  return (config.options.ui and config.options.ui.sidecar) or {}
end

local function winhl()
  return scfg().winhl or "Normal:Normal,FloatBorder:PearBorder,FloatTitle:PearTitleText,FloatFooter:PearSubtle"
end

local function ctx_opts(range)
  local c = config.options.context or {}
  return {
    max_context_lines = c.max_lines or 120,
    include_diagnostics = c.include_diagnostics ~= false,
    include_git_diff = c.include_git_diff ~= false,
    range = range,
  }
end

local function truncate_left(str, max_w)
  if not str or vim.fn.strdisplaywidth(str) <= max_w then
    return str
  end
  if max_w <= 2 then
    return str:sub(-max_w)
  end
  -- Keep tail (filename + line numbers) visible
  local trimmed = str
  while #trimmed > 1 and vim.fn.strdisplaywidth("…" .. trimmed) > max_w do
    local slash = trimmed:find("/", 1, true)
    if slash and slash < #trimmed then
      trimmed = trimmed:sub(slash + 1)
    else
      trimmed = trimmed:sub(2)
    end
  end
  return "…" .. trimmed
end

local function attached_label(max_w)
  if not source_buf or not vim.api.nvim_buf_is_valid(source_buf) then
    return nil
  end
  local name = vim.api.nvim_buf_get_name(source_buf)
  local rel = name ~= "" and vim.fn.fnamemodify(name, ":.") or "[No Name]"
  local out
  if source_range then
    out = string.format("%s:%d–%d", rel, source_range[1], source_range[2])
  elseif last_ctx and last_ctx.cursor_line then
    out = string.format("%s:%d", rel, last_ctx.cursor_line)
  else
    out = rel
  end
  if max_w then
    out = truncate_left(out, max_w)
  end
  return out
end

local function desired_prompt_height()
  if not prompt_buf or not vim.api.nvim_buf_is_valid(prompt_buf) then
    return 1
  end
  local n = vim.api.nvim_buf_line_count(prompt_buf)
  return math.max(1, math.min(5, n))
end

local function show_preview_pane(total_w)
  if preview_override ~= nil then
    if not preview_override then
      return false
    end
    return vim.o.columns >= 80 and total_w >= 72
  end
  local c = scfg()
  if c.preview_enabled ~= true then
    return false
  end
  local min_cols = c.min_preview_cols or 100
  return vim.o.columns >= min_cols and total_w >= 86
end

local function calc_layout()
  local c = scfg()
  local has_forced_preview = preview_override == true
  local w_opt = has_forced_preview and 0.86 or (c.width or 0.72)
  local h_opt = c.height or 0.74
  local max_w = has_forced_preview and 120 or (c.max_width or 96)
  local max_h = c.max_height or 34

  local total_w = (w_opt > 0 and w_opt < 1) and math.floor(vim.o.columns * w_opt) or math.floor(w_opt)
  local total_h = (h_opt > 0 and h_opt < 1) and math.floor(vim.o.lines * h_opt) or math.floor(h_opt)
  total_w = math.max(52, math.min(vim.o.columns - 4, math.min(max_w, total_w)))
  total_h = math.max(12, math.min(vim.o.lines - 4, math.min(max_h, total_h)))

  local start_col = math.max(0, math.floor((vim.o.columns - total_w) / 2))
  local start_row = math.max(0, math.floor((vim.o.lines - total_h) / 2) - 1)

  local prompt_h = desired_prompt_height()
  -- top border(1) + body + mid border(1) + prompt_h + bottom border(1)
  local body_h = math.max(5, total_h - prompt_h - 3)
  local has_preview = show_preview_pane(total_w)

  local chat_w, preview_w
  if has_preview then
    local p_frac = c.preview_width or 0.40
    preview_w = math.max(28, math.floor((total_w - 3) * p_frac))
    chat_w = math.max(30, total_w - 3 - preview_w)
  else
    preview_w = 0
    chat_w = math.max(40, total_w - 2)
  end

  return {
    row = start_row,
    col = start_col,
    total_w = total_w,
    body_h = body_h,
    prompt_h = prompt_h,
    chat_w = chat_w,
    preview_w = preview_w,
    has_preview = has_preview,
  }
end

---Build Concept A title chunks: left `● pear · file:line`, right `model effort`.
local function chat_title_chunks(width, include_right)
  local info = include_right and providers.active_info() or nil
  local model_txt = info and info.model or "offline"
  local eff_txt = info and info.effort or nil
  local right_w = include_right
      and (vim.fn.strdisplaywidth(model_txt) + (eff_txt and (1 + vim.fn.strdisplaywidth(eff_txt)) or 0) + 2)
    or 0

  -- Reserve space for dot + "pear · " + right side + filler
  local max_label_w = math.max(12, width - 16 - right_w)
  local chunks = {
    { " ● ", busy and "PearDotBusy" or "PearDotOk" },
    { "pear", "PearTitleText" },
  }
  local label = attached_label(max_label_w)
  if label then
    table.insert(chunks, { " · ", "PearSubtle" })
    table.insert(chunks, { label, "PearMuted" })
  end
  table.insert(chunks, { " ", "PearTitleText" })

  if include_right then
    local left_w = 0
    for _, ch in ipairs(chunks) do
      left_w = left_w + vim.fn.strdisplaywidth(ch[1])
    end
    local pad = width - left_w - right_w - 2
    if pad >= 2 then
      table.insert(chunks, { string.rep("─", pad), "PearBorder" })
      table.insert(chunks, { " " .. model_txt, "PearMuted" })
      if eff_txt then
        table.insert(chunks, { " " .. eff_txt, "PearSubtle" })
      end
      table.insert(chunks, { " ", "PearMuted" })
    end
  end

  return chunks
end

local function preview_title(preview_w)
  if latest_patch then
    return string.format(" Patch #%d · L%d–%d ", latest_patch.id or patch_seq, latest_patch.start_line, latest_patch.end_line)
  end
  local label = attached_label(math.max(12, (preview_w or 36) - 4))
  return label and (" " .. label .. " ") or " Context "
end

local function borders(has_preview)
  if has_preview then
    local chat_b = { "╭", "─", "┬", "│", "┴", "─", "├", "│" }
    local prev_b = { "", "─", "╮", "│", "┤", "─", "", "" }
    local prompt_b = { "", "", "", "│", "╯", "─", "╰", "│" }
    return chat_b, prev_b, prompt_b
  end
  local chat_b = { "╭", "─", "╮", "│", "┤", "─", "├", "│" }
  local prompt_b = { "", "", "", "│", "╯", "─", "╰", "│" }
  return chat_b, nil, prompt_b
end

local function safe_close_win(win)
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
end

local function apply_win_opts(win, opts)
  if not win or not vim.api.nvim_win_is_valid(win) then
    return
  end
  vim.wo[win].winhighlight = winhl()
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = opts.signcolumn or "no"
  vim.wo[win].foldcolumn = "0"
  vim.wo[win].wrap = opts.wrap ~= false
  vim.wo[win].linebreak = opts.wrap ~= false
  vim.wo[win].cursorline = opts.cursorline or false
  vim.wo[win].winfixwidth = false
  vim.wo[win].spell = false
  vim.wo[win].scrolloff = opts.scrolloff or 0
end

local function prompt_footer_chunks(total_w)
  if busy then
    return {
      { " ^c ", "PearFooterKey" },
      { "cancel ", "PearSubtle" },
    }
  end
  if total_w >= 68 then
    return {
      { " ^j ", "PearFooterKey" },
      { "newline  ", "PearSubtle" },
      { "^o ", "PearFooterKey" },
      { "preview  ", "PearSubtle" },
      { "^g ", "PearFooterKey" },
      { "model  ", "PearSubtle" },
      { "^c ", "PearFooterKey" },
      { "close ", "PearSubtle" },
    }
  end
  return {
    { " ^c ", "PearFooterKey" },
    { "close ", "PearSubtle" },
  }
end

local function update_prompt_decor()
  if not prompt_buf or not vim.api.nvim_buf_is_valid(prompt_buf) then
    return
  end
  vim.api.nvim_buf_clear_namespace(prompt_buf, PROMPT_NS, 0, -1)
  vim.api.nvim_buf_set_extmark(prompt_buf, PROMPT_NS, 0, 0, {
    sign_text = "›",
    sign_hl_group = "PearPromptSign",
  })

  local lines = vim.api.nvim_buf_get_lines(prompt_buf, 0, -1, false)
  local empty = #lines == 1 and lines[1] == ""
  if empty then
    local placeholder = busy and "Cancel with <C-c>…" or (#history > 0 and "Follow up…" or "Ask anything…")
    vim.api.nvim_buf_set_extmark(prompt_buf, PROMPT_NS, 0, 0, {
      virt_text = { { placeholder, "PearSubtle" } },
      virt_text_pos = "overlay",
      priority = 10,
    })
  end

  vim.api.nvim_buf_set_extmark(prompt_buf, PROMPT_NS, 0, 0, {
    virt_text = { { busy and "… " or "↵ send ", "PearSubtle" } },
    virt_text_pos = "right_align",
    priority = 5,
  })
end

local function render_preview()
  if not preview_buf or not vim.api.nvim_buf_is_valid(preview_buf) then
    return
  end
  if not preview_win or not vim.api.nvim_win_is_valid(preview_win) then
    return
  end

  local lines = {}
  local diff_hls = nil
  local code_ft = nil
  local cur_row = nil

  if latest_patch and source_buf and vim.api.nvim_buf_is_valid(source_buf) then
    local dlines, dhls = patch_util.build_diff(source_buf, latest_patch)
    if dlines and #dlines > 0 then
      lines = dlines
      diff_hls = dhls
    end
  end

  if #lines == 0 then
    local ctx = last_ctx or (source_buf and context.collect(source_buf, ctx_opts(source_range)))
    if ctx then
      code_ft = (ctx.filetype and ctx.filetype ~= "") and ctx.filetype or nil
      for i, l in ipairs(ctx.raw_lines or {}) do
        local lnum = ctx.start_line + i - 1
        if lnum == ctx.cursor_line then
          cur_row = i
        end
        table.insert(lines, l)
      end
      vim.wo[preview_win].number = true
    else
      lines = { "No active buffer attached." }
      vim.wo[preview_win].number = false
    end
  else
    vim.wo[preview_win].number = false
  end

  vim.bo[preview_buf].modifiable = true
  vim.api.nvim_buf_clear_namespace(preview_buf, PREVIEW_NS, 0, -1)
  vim.api.nvim_buf_set_lines(preview_buf, 0, -1, false, lines)
  if diff_hls then
    pcall(vim.treesitter.stop, preview_buf)
    patch_util.apply_highlights(preview_buf, PREVIEW_NS, 0, lines, diff_hls)
    vim.wo[preview_win].cursorline = false
  elseif code_ft then
    local lang = vim.treesitter.language.get_lang(code_ft) or code_ft
    pcall(vim.treesitter.start, preview_buf, lang)
    vim.wo[preview_win].cursorline = cur_row ~= nil
    if cur_row then
      pcall(vim.api.nvim_win_set_cursor, preview_win, { cur_row, 0 })
    end
  else
    pcall(vim.treesitter.stop, preview_buf)
    vim.wo[preview_win].cursorline = false
  end
  vim.bo[preview_buf].modifiable = false

  local lay = calc_layout()
  pcall(vim.api.nvim_win_set_config, preview_win, { title = preview_title(lay.preview_w), title_pos = "left" })
end

local function wrap_text(text, max_w)
  if max_w < 16 or vim.fn.strdisplaywidth(text) <= max_w then
    return { text }
  end
  local indent = text:match("^(%s*)") or ""
  -- Continuation indent aligns neatly past "- " bullets
  local cont_indent = indent
  if text:match("^%s*[-*]%s+") then
    cont_indent = indent .. "  "
  end

  local out = {}
  local cur = indent
  local body = text:sub(#indent + 1)
  local first_word = true
  for word in body:gmatch("%S+") do
    local w_len = vim.fn.strdisplaywidth(word)
    local c_len = vim.fn.strdisplaywidth(cur)
    if first_word then
      cur = cur .. word
      first_word = false
    elseif c_len + 1 + w_len <= max_w then
      cur = cur .. " " .. word
    else
      table.insert(out, cur)
      cur = cont_indent .. word
    end
  end
  if cur ~= "" or #out == 0 then
    table.insert(out, cur)
  end
  return out
end

---Strip inline markdown delimiters (`**bold**`, `` `code` ``) and return clean text + highlight spans.
---@param raw string
---@return string, table[]  -- cleaned_text, { { col_start, col_end, hl } }
local function parse_inline_md(raw)
  local out = {}
  local spans = {}
  local out_len = 0
  local i = 1
  local n = #raw

  local function push(s, hl)
    if s == "" then
      return
    end
    table.insert(out, s)
    if hl then
      table.insert(spans, { out_len, out_len + #s, hl })
    end
    out_len = out_len + #s
  end

  -- Subtle bullet replacement at start of line
  local lead, rest = raw:match("^(%s*)[-*]%s+(.*)$")
  if lead then
    push(lead, nil)
    push("• ", "PearBullet")
    raw = rest
    n = #raw
  end

  while i <= n do
    local two = raw:sub(i, i + 1)
    if two == "**" then
      local close = raw:find("**", i + 2, true)
      if close then
        local inner = raw:sub(i + 2, close - 1)
        -- Handle nested `code` inside **bold** cleanly
        local j = 1
        while j <= #inner do
          local bt = inner:find("`", j, true)
          if bt then
            local bt2 = inner:find("`", bt + 1, true)
            if bt2 then
              push(inner:sub(j, bt - 1), "PearBold")
              push(inner:sub(bt + 1, bt2 - 1), "PearCode")
              j = bt2 + 1
            else
              push(inner:sub(j), "PearBold")
              break
            end
          else
            push(inner:sub(j), "PearBold")
            break
          end
        end
        i = close + 2
      else
        push("*", nil)
        i = i + 1
      end
    elseif raw:sub(i, i) == "`" then
      local close = raw:find("`", i + 1, true)
      if close then
        push(raw:sub(i + 1, close - 1), "PearCode")
        i = close + 1
      else
        push("`", nil)
        i = i + 1
      end
    else
      local next_special = raw:find("[*`]", i)
      if not next_special then
        push(raw:sub(i), nil)
        break
      elseif next_special > i then
        push(raw:sub(i, next_special - 1), nil)
        i = next_special
      else
        push(raw:sub(i, i), nil)
        i = i + 1
      end
    end
  end

  return table.concat(out), spans
end

local function append_bar_marks(bar_marks, start_row, end_row, hl)
  for r = start_row, end_row do
    table.insert(bar_marks, { row = r, hl = hl })
  end
end

local function render_chat_only()
  if not chat_buf or not vim.api.nvim_buf_is_valid(chat_buf) then
    return
  end

  local lay = calc_layout()
  -- Reserve 1 col signbar + 1 col left pad + 2 col right breathing room
  local wrap_w = math.max(24, lay.chat_w - 5)

  local lines = {}
  local bar_marks = {}
  local virt_marks = {}
  local span_hls = {}
  local diff_blocks = {}
  local line_hls = {}
  local show_inline_diff = not (preview_win and vim.api.nvim_win_is_valid(preview_win))

  local function emit_md_lines(text, bar_hl, base_hl)
    local in_fence = false
    for _, raw in ipairs(vim.split(text or "", "\n", { plain = true })) do
      if raw:match("^%s*```") then
        in_fence = not in_fence
      elseif in_fence then
        local r = #lines
        table.insert(lines, "  " .. raw)
        table.insert(line_hls, { row = r, hl = "PearCode" })
        table.insert(bar_marks, { row = r, hl = bar_hl })
      else
        local clean, spans = parse_inline_md(raw)
        local wrapped = wrap_text(clean, wrap_w)
        -- Map spans onto wrapped lines cleanly (when unwrapped, exact spans; when wrapped, keep base + match code/bold substrings)
        for wi, wl in ipairs(wrapped) do
          local r = #lines
          local rendered = " " .. wl
          table.insert(lines, rendered)
          table.insert(bar_marks, { row = r, hl = bar_hl })
          if base_hl then
            table.insert(line_hls, { row = r, hl = base_hl })
          end
          if #wrapped == 1 then
            for _, sp in ipairs(spans) do
              table.insert(span_hls, { row = r, col_s = sp[1] + 1, col_e = sp[2] + 1, hl = sp[3] })
            end
          else
            -- Re-apply inline code/bold highlights accurately on each wrapped line
            local _ = wi
            for _, sp in ipairs(spans) do
              local needle = clean:sub(sp[1] + 1, sp[2])
              if needle ~= "" then
                local pos = wl:find(needle, 1, true)
                if pos then
                  table.insert(span_hls, { row = r, col_s = pos, col_e = pos + #needle, hl = sp[3] })
                end
              end
            end
          end
        end
      end
    end
  end

  if #history == 0 and not busy then
    local top_pad = math.max(1, math.floor((lay.body_h - 3) / 2))
    for _ = 1, top_pad do
      table.insert(lines, "")
    end
    local label = attached_label(math.max(20, lay.chat_w - 16))
    local lead = label and ("Ask about " .. label) or "Ask pear anything"
    local lead_row = #lines
    table.insert(lines, " " .. lead)
    table.insert(line_hls, { row = lead_row, hl = "PearMuted" })

    local hint_row = #lines
    table.insert(lines, " ^r review · ^o context · ^g model · ^p agent")
    table.insert(line_hls, { row = hint_row, hl = "PearSubtle" })
  else
    table.insert(lines, "") -- top breathing room
    for _, msg in ipairs(history) do
      local is_user = msg.role == "user"
      local bar_hl = is_user and "PearUserBar" or "PearAgentBar"
      local body_hl = is_user and "PearUserBody" or "PearBody"
      emit_md_lines(msg.text or "", bar_hl, body_hl)

      if msg.patch and type(msg.patch.lines) == "table" then
        local dlines, dhls = msg.diff_lines, msg.diff_hls
        if not dlines and source_buf and vim.api.nvim_buf_is_valid(source_buf) then
          dlines, dhls = patch_util.build_diff(source_buf, msg.patch)
          msg.diff_lines = dlines
          msg.diff_hls = dhls
        end
        if dlines and #dlines > 0 then
          if show_inline_diff then
            table.insert(lines, "")
            local hdr_row = #lines
            local f_label = attached_label(36) or "buffer"
            table.insert(lines, string.format(" %s · L%d–%d", f_label, msg.patch.start_line, msg.patch.end_line))
            table.insert(line_hls, { row = hdr_row, hl = "PearDiffHeader" })
            table.insert(bar_marks, { row = hdr_row, hl = bar_hl })
            local is_latest = (latest_patch and msg.patch.id and latest_patch.id == msg.patch.id)
            if is_latest then
              table.insert(virt_marks, {
                row = hdr_row,
                virt_text = { { "^a apply ", "PearDiffApply" } },
                virt_text_pos = "right_align",
              })
            end

            local base_row = #lines
            local padded = {}
            for _, dl in ipairs(dlines) do
              local p = " " .. dl
              table.insert(padded, p)
              table.insert(lines, p)
            end
            append_bar_marks(bar_marks, base_row, #lines - 1, bar_hl)
            table.insert(diff_blocks, { base_row = base_row, lines = padded, hls = dhls or {} })
          else
            local badge_row = #lines
            table.insert(lines, string.format(" patch #%d → preview (^a apply)", msg.patch.id or 0))
            table.insert(line_hls, { row = badge_row, hl = "PearDiffApply" })
            table.insert(bar_marks, { row = badge_row, hl = bar_hl })
          end
        end
      end

      table.insert(lines, "")
    end
  end

  if busy then
    local role_row = #lines
    local pname = stream_provider or (providers.active_info() and providers.active_info().provider) or "pear"
    table.insert(lines, " ● " .. pname)
    table.insert(line_hls, { row = role_row, hl = "PearDotBusy" })
    table.insert(bar_marks, { row = role_row, hl = "PearAgentBar" })

    if stream_text ~= "" then
      emit_md_lines(stream_text .. " ▌", "PearAgentBar", "PearBody")
    else
      local r = #lines
      table.insert(lines, " …")
      table.insert(line_hls, { row = r, hl = "PearMuted" })
      table.insert(bar_marks, { row = r, hl = "PearAgentBar" })
    end
    table.insert(lines, "")
  end

  vim.bo[chat_buf].modifiable = true
  vim.api.nvim_buf_clear_namespace(chat_buf, CHAT_NS, 0, -1)
  vim.api.nvim_buf_set_lines(chat_buf, 0, -1, false, lines)

  for _, b in ipairs(bar_marks) do
    vim.api.nvim_buf_set_extmark(chat_buf, CHAT_NS, b.row, 0, {
      sign_text = "▎",
      sign_hl_group = b.hl,
      priority = 10,
    })
  end
  for _, lh in ipairs(line_hls) do
    local len = #(lines[lh.row + 1] or "")
    vim.api.nvim_buf_set_extmark(chat_buf, CHAT_NS, lh.row, 0, {
      end_col = len,
      hl_group = lh.hl,
      priority = 7,
    })
  end
  for _, sh in ipairs(span_hls) do
    local len = #(lines[sh.row + 1] or "")
    if sh.col_s < len then
      vim.api.nvim_buf_set_extmark(chat_buf, CHAT_NS, sh.row, sh.col_s, {
        end_col = math.min(len, sh.col_e),
        hl_group = sh.hl,
        priority = 9,
      })
    end
  end
  for _, vm in ipairs(virt_marks) do
    vim.api.nvim_buf_set_extmark(chat_buf, CHAT_NS, vm.row, 0, {
      virt_text = vm.virt_text,
      virt_text_pos = vm.virt_text_pos,
      priority = 9,
    })
  end
  for _, blk in ipairs(diff_blocks) do
    patch_util.apply_highlights(chat_buf, CHAT_NS, blk.base_row, blk.lines, blk.hls)
  end

  vim.bo[chat_buf].modifiable = false

  if chat_win and vim.api.nvim_win_is_valid(chat_win) then
    pcall(vim.api.nvim_win_set_config, chat_win, {
      title = chat_title_chunks(lay.chat_w, not lay.has_preview),
      title_pos = "left",
    })
    if #history > 0 or busy then
      local last = vim.api.nvim_buf_line_count(chat_buf)
      pcall(vim.api.nvim_win_set_cursor, chat_win, { last, 0 })
    else
      pcall(vim.api.nvim_win_set_cursor, chat_win, { 1, 0 })
    end
  end

  if prompt_win and vim.api.nvim_win_is_valid(prompt_win) then
    pcall(vim.api.nvim_win_set_config, prompt_win, {
      footer = prompt_footer_chunks(lay.total_w),
      footer_pos = "right",
    })
  end

  update_prompt_decor()
end

local function schedule_stream_render()
  stream_dirty = true
  if stream_timer_active then
    return
  end
  stream_timer_active = true
  vim.defer_fn(function()
    stream_timer_active = false
    if stream_dirty and M.is_open() then
      stream_dirty = false
      render_chat_only()
    end
  end, 40)
end

function M.render()
  render_chat_only()
  render_preview()
end

local open_windows

local function maybe_resize_prompt()
  if not M.is_open() then
    return
  end
  local h = desired_prompt_height()
  if h ~= current_prompt_h then
    open_windows()
  end
end

local function set_prompt_lines(lines)
  if not prompt_buf or not vim.api.nvim_buf_is_valid(prompt_buf) then
    return
  end
  vim.api.nvim_buf_set_lines(prompt_buf, 0, -1, false, lines)
  if prompt_win and vim.api.nvim_win_is_valid(prompt_win) then
    local last = #lines
    local col = #(lines[last] or "")
    pcall(vim.api.nvim_win_set_cursor, prompt_win, { last, col })
  end
  update_prompt_decor()
  maybe_resize_prompt()
end

local function history_prev()
  if #sent_prompts == 0 or not prompt_buf or not prompt_win or not vim.api.nvim_win_is_valid(prompt_win) then
    return
  end
  local cur_row = vim.api.nvim_win_get_cursor(prompt_win)[1]
  if cur_row > 1 then
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Up>", true, false, true), "n", false)
    return
  end
  if not prompt_hist_idx then
    prompt_draft = table.concat(vim.api.nvim_buf_get_lines(prompt_buf, 0, -1, false), "\n")
    prompt_hist_idx = #sent_prompts
  elseif prompt_hist_idx > 1 then
    prompt_hist_idx = prompt_hist_idx - 1
  end
  set_prompt_lines(vim.split(sent_prompts[prompt_hist_idx], "\n", { plain = true }))
end

local function history_next()
  if not prompt_hist_idx or not prompt_buf or not prompt_win or not vim.api.nvim_win_is_valid(prompt_win) then
    if prompt_win and vim.api.nvim_win_is_valid(prompt_win) then
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Down>", true, false, true), "n", false)
    end
    return
  end
  local cur_row = vim.api.nvim_win_get_cursor(prompt_win)[1]
  local total = vim.api.nvim_buf_line_count(prompt_buf)
  if cur_row < total then
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Down>", true, false, true), "n", false)
    return
  end
  if prompt_hist_idx < #sent_prompts then
    prompt_hist_idx = prompt_hist_idx + 1
    set_prompt_lines(vim.split(sent_prompts[prompt_hist_idx], "\n", { plain = true }))
  else
    prompt_hist_idx = nil
    set_prompt_lines(vim.split(prompt_draft, "\n", { plain = true }))
  end
end

local function submit_prompt()
  if not prompt_buf or not vim.api.nvim_buf_is_valid(prompt_buf) then
    return
  end
  local lines = vim.api.nvim_buf_get_lines(prompt_buf, 0, -1, false)
  local text = vim.trim(table.concat(lines, "\n"))
  if text == "" then
    return
  end
  table.insert(sent_prompts, text)
  prompt_hist_idx = nil
  prompt_draft = ""
  set_prompt_lines({ "" })
  M.ask(text, source_buf, source_range)
end

local function cancel_inflight()
  request_seq = request_seq + 1
  if inflight then
    inflight.cancel()
    inflight = nil
  end
  busy = false
  stream_text = ""
  stream_provider = nil
  stream_dirty = false
end

local function cancel_or_close()
  if busy then
    cancel_inflight()
    M.render()
    return
  end
  M.close()
end

local function focus_prompt()
  if prompt_win and vim.api.nvim_win_is_valid(prompt_win) then
    vim.api.nvim_set_current_win(prompt_win)
    vim.cmd("startinsert!")
  end
end

local function focus_chat()
  if chat_win and vim.api.nvim_win_is_valid(chat_win) then
    vim.cmd("stopinsert")
    vim.api.nvim_set_current_win(chat_win)
  end
end

local function setup_shared_keymaps(buf)
  local function map(modes, lhs, fn, desc)
    vim.keymap.set(modes, lhs, fn, { buffer = buf, silent = true, nowait = true, desc = "pear: " .. desc })
  end

  map({ "n", "i" }, "<C-c>", cancel_or_close, "Cancel / close chat")
  -- Use <C-g> instead of <C-m> because terminals equate <C-m> with <CR>.
  map({ "n", "i" }, "<C-g>", function()
    vim.cmd("stopinsert")
    require("pear").pick_model()
  end, "Pick model")
  map({ "n", "i" }, "<C-e>", function()
    vim.cmd("stopinsert")
    require("pear").pick_effort()
  end, "Pick effort")
  map({ "n", "i" }, "<C-p>", function()
    vim.cmd("stopinsert")
    require("pear").pick_provider()
  end, "Pick agent")
  map({ "n", "i" }, "<C-a>", function()
    M.apply_latest()
  end, "Apply latest patch")
  map({ "n", "i" }, "<C-r>", function()
    M.ask("Review the attached code for bugs, edge cases, or cleaner improvements.", source_buf, source_range)
  end, "Review attached code")
  map({ "n", "i" }, "<C-l>", function()
    history = {}
    latest_patch = nil
    M.render()
  end, "Clear chat")
  map({ "n", "i" }, "<C-o>", function()
    M.toggle_preview()
  end, "Toggle preview pane")
end

local function ensure_buffers()
  if not chat_buf or not vim.api.nvim_buf_is_valid(chat_buf) then
    chat_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[chat_buf].buftype = "nofile"
    vim.bo[chat_buf].bufhidden = "hide"
    vim.bo[chat_buf].swapfile = false
    vim.bo[chat_buf].filetype = "pear_chat"
    pcall(vim.api.nvim_buf_set_name, chat_buf, "pear://sidecar")

    setup_shared_keymaps(chat_buf)
    local kopts = { buffer = chat_buf, silent = true, nowait = true }
    vim.keymap.set("n", "q", M.close, kopts)
    vim.keymap.set("n", "<Esc>", M.close, kopts)
    vim.keymap.set("n", "i", focus_prompt, kopts)
    vim.keymap.set("n", "<CR>", focus_prompt, kopts)
    vim.keymap.set("n", "a", M.apply_latest, kopts)
    vim.keymap.set("n", "r", function()
      M.ask("Review the attached code for bugs, edge cases, or cleaner improvements.", source_buf, source_range)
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

  if not preview_buf or not vim.api.nvim_buf_is_valid(preview_buf) then
    preview_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[preview_buf].buftype = "nofile"
    vim.bo[preview_buf].bufhidden = "hide"
    vim.bo[preview_buf].swapfile = false
    vim.bo[preview_buf].filetype = "pear_preview"
    setup_shared_keymaps(preview_buf)
    vim.keymap.set("n", "q", M.close, { buffer = preview_buf, silent = true, nowait = true })
    vim.keymap.set("n", "<Esc>", M.close, { buffer = preview_buf, silent = true, nowait = true })
    vim.keymap.set("n", "<C-h>", focus_chat, { buffer = preview_buf, silent = true, nowait = true })
    vim.keymap.set("n", "i", focus_prompt, { buffer = preview_buf, silent = true, nowait = true })
  end

  if not prompt_buf or not vim.api.nvim_buf_is_valid(prompt_buf) then
    prompt_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[prompt_buf].buftype = "nofile"
    vim.bo[prompt_buf].bufhidden = "hide"
    vim.bo[prompt_buf].swapfile = false
    vim.bo[prompt_buf].filetype = "pear_prompt"
    vim.api.nvim_buf_set_lines(prompt_buf, 0, -1, false, { "" })

    setup_shared_keymaps(prompt_buf)
    vim.keymap.set("i", "<CR>", submit_prompt, { buffer = prompt_buf, silent = true, nowait = true })
    vim.keymap.set("i", "<C-j>", "<CR>", { buffer = prompt_buf, silent = true, nowait = true })
    vim.keymap.set("n", "<CR>", submit_prompt, { buffer = prompt_buf, silent = true, nowait = true })
    vim.keymap.set("n", "q", M.close, { buffer = prompt_buf, silent = true, nowait = true })
    vim.keymap.set("n", "<Esc>", M.close, { buffer = prompt_buf, silent = true, nowait = true })
    vim.keymap.set({ "n", "i" }, "<C-k>", focus_chat, { buffer = prompt_buf, silent = true, nowait = true })
    vim.keymap.set({ "n", "i" }, "<Up>", history_prev, { buffer = prompt_buf, silent = true, nowait = true })
    vim.keymap.set({ "n", "i" }, "<Down>", history_next, { buffer = prompt_buf, silent = true, nowait = true })

    vim.api.nvim_clear_autocmds({ group = PROMPT_GROUP, buffer = prompt_buf })
    vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
      group = PROMPT_GROUP,
      buffer = prompt_buf,
      callback = function()
        update_prompt_decor()
        maybe_resize_prompt()
      end,
    })
  end
end

open_windows = function()
  local lay = calc_layout()
  current_prompt_h = lay.prompt_h
  local chat_b, prev_b, prompt_b = borders(lay.has_preview)

  local chat_cfg = {
    relative = "editor",
    row = lay.row,
    col = lay.col,
    width = lay.chat_w,
    height = lay.body_h,
    style = "minimal",
    border = chat_b,
    title = chat_title_chunks(lay.chat_w, not lay.has_preview),
    title_pos = "left",
    zindex = 50,
  }
  if chat_win and vim.api.nvim_win_is_valid(chat_win) then
    vim.api.nvim_win_set_config(chat_win, chat_cfg)
  else
    chat_win = vim.api.nvim_open_win(chat_buf, false, chat_cfg)
  end
  apply_win_opts(chat_win, { wrap = false, signcolumn = "yes:1" })

  if lay.has_preview then
    local prev_cfg = {
      relative = "editor",
      row = lay.row,
      col = lay.col + lay.chat_w + 1,
      width = lay.preview_w,
      height = lay.body_h,
      style = "minimal",
      border = prev_b,
      title = preview_title(lay.preview_w),
      title_pos = "left",
      zindex = 50,
    }
    if preview_win and vim.api.nvim_win_is_valid(preview_win) then
      vim.api.nvim_win_set_config(preview_win, prev_cfg)
    else
      preview_win = vim.api.nvim_open_win(preview_buf, false, prev_cfg)
    end
    apply_win_opts(preview_win, { wrap = false })
  else
    local old_prev = preview_win
    preview_win = nil
    safe_close_win(old_prev)
  end

  local prompt_cfg = {
    relative = "editor",
    row = lay.row + lay.body_h + 1,
    col = lay.col,
    width = lay.total_w - 2,
    height = lay.prompt_h,
    style = "minimal",
    border = prompt_b,
    footer = prompt_footer_chunks(lay.total_w),
    footer_pos = "right",
    zindex = 51,
  }
  if prompt_win and vim.api.nvim_win_is_valid(prompt_win) then
    vim.api.nvim_win_set_config(prompt_win, prompt_cfg)
  else
    prompt_win = vim.api.nvim_open_win(prompt_buf, true, prompt_cfg)
  end
  apply_win_opts(prompt_win, { wrap = true, signcolumn = "yes:1" })
  update_prompt_decor()
end

function M.is_open()
  return chat_win ~= nil and vim.api.nvim_win_is_valid(chat_win)
end

function M.toggle_preview()
  if not M.is_open() then
    return
  end
  local lay = calc_layout()
  preview_override = not lay.has_preview
  open_windows()
  M.render()
end

local function is_own_win(win)
  return win ~= nil and (win == chat_win or win == prompt_win or win == preview_win)
end

function M.close()
  if closing then
    return
  end
  closing = true
  cancel_inflight()
  local ok_p, picker = pcall(require, "pear.ui.picker")
  if ok_p and picker.is_open() then
    picker.close(false)
  end
  pcall(vim.cmd, "stopinsert")
  vim.api.nvim_clear_autocmds({ group = RESIZE_GROUP })
  vim.api.nvim_clear_autocmds({ group = WIN_CLOSE_GROUP })
  local cw, pw, prw = chat_win, prompt_win, preview_win
  prompt_win, preview_win, chat_win = nil, nil, nil
  safe_close_win(pw)
  safe_close_win(prw)
  safe_close_win(cw)
  if source_win and vim.api.nvim_win_is_valid(source_win) then
    pcall(vim.api.nvim_set_current_win, source_win)
  end
  closing = false
end

---@param target_buf? integer
---@param range? integer[]
function M.open(target_buf, range)
  local cur_buf = vim.api.nvim_get_current_buf()
  local cur_win = vim.api.nvim_get_current_win()
  local is_own = (cur_buf == chat_buf or cur_buf == prompt_buf or cur_buf == preview_buf)

  if not is_own then
    source_win = cur_win
  end
  if target_buf and vim.api.nvim_buf_is_valid(target_buf) then
    source_buf = target_buf
  elseif not is_own and vim.bo[cur_buf].buftype == "" then
    source_buf = cur_buf
  end
  if range ~= nil then
    source_range = range
  elseif not is_own then
    source_range = nil
  end
  if source_buf and vim.api.nvim_buf_is_valid(source_buf) then
    last_ctx = context.collect(source_buf, ctx_opts(source_range))
  end

  ensure_buffers()
  open_windows()
  M.render()

  vim.api.nvim_clear_autocmds({ group = RESIZE_GROUP })
  vim.api.nvim_create_autocmd("VimResized", {
    group = RESIZE_GROUP,
    callback = function()
      if M.is_open() then
        open_windows()
        M.render()
      end
    end,
  })

  -- If the user runs :q / :close on any single pane, tear down the whole overlay.
  vim.api.nvim_clear_autocmds({ group = WIN_CLOSE_GROUP })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = WIN_CLOSE_GROUP,
    callback = function(ev)
      if closing then
        return
      end
      local closed = tonumber(ev.match)
      if is_own_win(closed) then
        vim.schedule(function()
          if not closing and (chat_win or prompt_win or preview_win) then
            M.close()
          end
        end)
      end
    end,
  })

  if prompt_win and vim.api.nvim_win_is_valid(prompt_win) then
    vim.api.nvim_set_current_win(prompt_win)
  end
end

function M.toggle(range)
  if M.is_open() then
    M.close()
  else
    M.open(nil, range)
    focus_prompt()
  end
end

function M.apply_latest()
  if not latest_patch then
    vim.notify("pear: no suggested patch in chat", vim.log.levels.INFO)
    return false
  end
  if not source_buf or not vim.api.nvim_buf_is_valid(source_buf) then
    vim.notify("pear: source buffer is no longer open", vim.log.levels.WARN)
    return false
  end
  local ok, err = patch_util.apply(source_buf, latest_patch)
  if not ok then
    vim.notify("pear: " .. tostring(err), vim.log.levels.WARN)
    return false
  end
  local applied_id = latest_patch.id or patch_seq
  latest_patch = nil
  last_ctx = context.collect(source_buf, ctx_opts(source_range))
  table.insert(history, {
    role = "pear",
    provider = "local",
    text = string.format("✓ Applied patch #%d.", applied_id),
  })
  M.render()
  return true
end

---@param question string
---@param target_buf? integer
---@param range? integer[]
function M.ask(question, target_buf, range)
  if not question or vim.trim(question) == "" then
    return
  end
  M.open(target_buf, range)

  cancel_inflight()

  if not source_buf or not vim.api.nvim_buf_is_valid(source_buf) then
    vim.notify("pear: no active code buffer to attach", vim.log.levels.WARN)
    return
  end

  local adapter = providers.resolve()
  local pname = adapter and adapter.name or "ai"
  local target = source_buf
  local target_range = source_range
  local my_req = request_seq

  table.insert(history, { role = "user", text = question })
  busy = true
  stream_text = ""
  stream_provider = pname
  M.render()

  context.collect_async(target, ctx_opts(target_range), function(ctx)
    if my_req ~= request_seq then
      return
    end
    if not ctx then
      busy = false
      M.render()
      return
    end
    last_ctx = ctx
    local prior = (#history > 1) and vim.list_slice(history, 1, #history - 1) or {}
    local full_prompt = prompt.build_sidecar(ctx, prior, question)

    inflight = providers.complete(full_prompt, function(err, raw)
      if my_req ~= request_seq then
        return
      end
      inflight = nil
      busy = false
      stream_text = ""
      stream_provider = nil
      stream_dirty = false
      if err == "cancelled" then
        M.render()
        return
      end
      if err then
        table.insert(history, { role = "pear", provider = pname, text = "Error: " .. err })
        M.render()
        return
      end

      local cleaned, patch = prompt.parse_sidecar(raw or "")
      local dlines, dhls = nil, nil
      if patch then
        if vim.api.nvim_buf_is_valid(target) then
          patch_util.snapshot(target, patch)
          dlines, dhls = patch_util.build_diff(target, patch)
        end
        patch_seq = patch_seq + 1
        patch.id = patch_seq
        latest_patch = patch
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
    end, function(accumulated)
      if my_req ~= request_seq then
        return
      end
      stream_text = accumulated
      schedule_stream_render()
    end)
  end)
end

---Open the floating chat focused right on the prompt bar.
---@param target_buf? integer
---@param range? integer[]
function M.prompt_user(target_buf, range)
  M.open(target_buf, range)
  focus_prompt()
end

return M
