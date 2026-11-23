local config = require("pear.config")

local M = {}

local NS = vim.api.nvim_create_namespace("pear_whisper")
local PEEK_NS = vim.api.nvim_create_namespace("pear_peek")

---@type table<integer, table>  bufnr -> suggestion
local active = {}
---@type integer|nil
local peek_win = nil
---@type integer|nil
local peek_buf = nil

function M.setup_highlights()
  vim.api.nvim_set_hl(0, "PearWhisperSign", { link = "DiagnosticOk", default = true })
  vim.api.nvim_set_hl(0, "PearWhisperText", { link = "Comment", default = true })
  vim.api.nvim_set_hl(0, "PearWhisperWarn", { link = "DiagnosticWarn", default = true })
  vim.api.nvim_set_hl(0, "PearWhisperError", { link = "DiagnosticError", default = true })
  vim.api.nvim_set_hl(0, "PearWhisperBorder", { link = "FloatBorder", default = true })
  vim.api.nvim_set_hl(0, "PearPeekTitle", { link = "Title", default = true })
  vim.api.nvim_set_hl(0, "PearPeekFooter", { link = "Comment", default = true })
  vim.api.nvim_set_hl(0, "PearDiffHeader", { link = "Special", default = true })
  vim.api.nvim_set_hl(0, "PearDiffAdd", { link = "DiffAdd", default = true })
  vim.api.nvim_set_hl(0, "PearDiffDelete", { link = "DiffDelete", default = true })
  vim.api.nvim_set_hl(0, "PearDiffContext", { link = "Comment", default = true })
  vim.api.nvim_set_hl(0, "PearDiffAddSign", { link = "DiagnosticOk", default = true })
  vim.api.nvim_set_hl(0, "PearDiffDelSign", { link = "DiagnosticError", default = true })
  vim.api.nvim_set_hl(0, "PearStatusEffort", { link = "Comment", default = true })
end

local function close_peek()
  if peek_win and vim.api.nvim_win_is_valid(peek_win) then
    pcall(vim.api.nvim_win_close, peek_win, true)
  end
  peek_win = nil
  peek_buf = nil
end

---@param bufnr integer
function M.clear(bufnr)
  active[bufnr] = nil
  if vim.api.nvim_buf_is_valid(bufnr) then
    vim.api.nvim_buf_clear_namespace(bufnr, NS, 0, -1)
  end
  close_peek()
end

---@param bufnr integer
---@return table|nil
function M.get(bufnr)
  return active[bufnr]
end

---@param bufnr integer
---@param suggestion table
function M.show(bufnr, suggestion)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  M.clear(bufnr)

  local total = vim.api.nvim_buf_line_count(bufnr)
  local line = math.max(1, math.min(total, tonumber(suggestion.line) or 1))
  suggestion.line = line
  active[bufnr] = suggestion

  local wcfg = config.options.ui.whisper
  if not wcfg.enabled then
    return
  end

  local summary = suggestion.summary or ""
  if #summary > (wcfg.max_summary_len or 72) then
    summary = summary:sub(1, (wcfg.max_summary_len or 72) - 1) .. "…"
  end

  local sign_hl = "PearWhisperSign"
  if suggestion.severity == "error" then
    sign_hl = "PearWhisperError"
  elseif suggestion.severity == "warn" then
    sign_hl = "PearWhisperWarn"
  end

  local peek_key = (config.options.keymaps and config.options.keymaps.peek) or "<leader>pp"
  local virt = {
    { "  " .. (wcfg.sign or "🍐") .. " ", sign_hl },
    { summary .. " · " .. peek_key, "PearWhisperText" },
  }

  local ext_opts = {
    virt_text = virt,
    virt_text_pos = "eol",
    hl_mode = "combine",
    priority = wcfg.sign_priority or 20,
  }
  if wcfg.sign and wcfg.sign ~= "" then
    ext_opts.sign_text = wcfg.sign
    ext_opts.sign_hl_group = sign_hl
  end

  vim.api.nvim_buf_set_extmark(bufnr, NS, line - 1, 0, ext_opts)
end

---Apply a replacement patch (`{ start_line, end_line, lines }`) to `bufnr`.
---@param bufnr integer
---@param replace table
---@return boolean, string|nil
function M.apply_patch(bufnr, replace)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return false, "buffer is no longer valid"
  end
  if not replace or type(replace.lines) ~= "table" then
    return false, "no replacement lines in suggestion"
  end
  local total = vim.api.nvim_buf_line_count(bufnr)
  local s = math.max(1, math.min(total + 1, tonumber(replace.start_line) or 1))
  local e = math.max(s - 1, math.min(total, tonumber(replace.end_line) or s))

  vim.api.nvim_buf_set_lines(bufnr, s - 1, e, false, replace.lines)
  return true, nil
end

---Apply the active whisper suggestion for `bufnr`.
---@param bufnr? integer
---@return boolean
function M.apply(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local sug = active[bufnr]
  if not sug then
    vim.notify("pear: no active suggestion for this buffer", vim.log.levels.INFO)
    return false
  end
  if not sug.replace then
    vim.notify("pear: suggestion has no auto-patch; open Sidecar to discuss", vim.log.levels.INFO)
    return false
  end

  local ok, err = M.apply_patch(bufnr, sug.replace)
  if not ok then
    vim.notify("pear: failed to apply patch: " .. tostring(err), vim.log.levels.ERROR)
    return false
  end

  M.clear(bufnr)
  vim.notify("pear: applied suggestion", vim.log.levels.INFO)
  return true
end

---Build a real unified diff (with buffer line numbers and highlight specs) for a replace patch.
---@param bufnr integer
---@param replace table
---@return string[], table[]
function M.build_real_diff(bufnr, replace)
  local total = vim.api.nvim_buf_line_count(bufnr)
  local ctx_radius = 2
  local s = math.max(1, math.min(total + 1, tonumber(replace.start_line) or 1))
  local e = math.max(s - 1, math.min(total, tonumber(replace.end_line) or s))

  local ctx_start = math.max(1, s - ctx_radius)
  local ctx_end = math.min(total, e + ctx_radius)

  local before_ctx = vim.api.nvim_buf_get_lines(bufnr, ctx_start - 1, s - 1, false)
  local orig_target = vim.api.nvim_buf_get_lines(bufnr, s - 1, e, false)
  local after_ctx = vim.api.nvim_buf_get_lines(bufnr, e, ctx_end, false)

  local old_lines = {}
  vim.list_extend(old_lines, before_ctx)
  vim.list_extend(old_lines, orig_target)
  vim.list_extend(old_lines, after_ctx)

  local new_lines = {}
  vim.list_extend(new_lines, before_ctx)
  vim.list_extend(new_lines, replace.lines)
  vim.list_extend(new_lines, after_ctx)

  local old_str = table.concat(old_lines, "\n") .. "\n"
  local new_str = table.concat(new_lines, "\n") .. "\n"
  local unified = vim.diff(old_str, new_str, {
    result_type = "unified",
    ctxlen = ctx_radius,
  })

  local out_lines = {}
  local hl_specs = {} -- { row_offset (0-based), kind }

  local old_lnum = ctx_start
  local new_lnum = ctx_start

  for _, dline in ipairs(vim.split(unified or "", "\n", { plain = true })) do
    if dline ~= "" then
      local a_start, a_count, b_start, b_count = dline:match("^@@ %-(%d+),?(%d*) %+(%d+),?(%d*) @@")
      if a_start then
        old_lnum = ctx_start + tonumber(a_start) - 1
        new_lnum = ctx_start + tonumber(b_start) - 1
        local ac = (a_count ~= "" and a_count) or "1"
        local bc = (b_count ~= "" and b_count) or "1"
        table.insert(out_lines, string.format("@@ -%d,%s +%d,%s @@", old_lnum, ac, new_lnum, bc))
        table.insert(hl_specs, { idx = #out_lines - 1, kind = "header" })
      else
        local prefix = dline:sub(1, 1)
        local text = dline:sub(2)
        if prefix == "-" then
          table.insert(out_lines, string.format(" %4d  - │ %s", old_lnum, text))
          table.insert(hl_specs, { idx = #out_lines - 1, kind = "del" })
          old_lnum = old_lnum + 1
        elseif prefix == "+" then
          table.insert(out_lines, string.format(" %4d  + │ %s", new_lnum, text))
          table.insert(hl_specs, { idx = #out_lines - 1, kind = "add" })
          new_lnum = new_lnum + 1
        elseif prefix == " " then
          table.insert(out_lines, string.format(" %4d    │ %s", old_lnum, text))
          table.insert(hl_specs, { idx = #out_lines - 1, kind = "ctx" })
          old_lnum = old_lnum + 1
          new_lnum = new_lnum + 1
        end
      end
    end
  end

  return out_lines, hl_specs
end

---Apply diff highlight extmarks to `target_buf` in `ns` starting at `base_row` (0-based).
---@param target_buf integer
---@param ns integer
---@param base_row integer
---@param diff_lines string[]
---@param diff_hls table[]
function M.apply_diff_highlights(target_buf, ns, base_row, diff_lines, diff_hls)
  for _, h in ipairs(diff_hls) do
    local row = base_row + h.idx
    local line_len = #(diff_lines[h.idx + 1] or "")
    if h.kind == "header" then
      vim.api.nvim_buf_set_extmark(target_buf, ns, row, 0, {
        end_col = line_len,
        hl_group = "PearDiffHeader",
      })
    elseif h.kind == "add" then
      vim.api.nvim_buf_set_extmark(target_buf, ns, row, 0, {
        line_hl_group = "PearDiffAdd",
      })
      vim.api.nvim_buf_set_extmark(target_buf, ns, row, 0, {
        end_col = math.min(11, line_len),
        hl_group = "PearDiffAddSign",
      })
    elseif h.kind == "del" then
      vim.api.nvim_buf_set_extmark(target_buf, ns, row, 0, {
        line_hl_group = "PearDiffDelete",
      })
      vim.api.nvim_buf_set_extmark(target_buf, ns, row, 0, {
        end_col = math.min(11, line_len),
        hl_group = "PearDiffDelSign",
      })
    elseif h.kind == "ctx" then
      vim.api.nvim_buf_set_extmark(target_buf, ns, row, 0, {
        end_col = math.min(11, line_len),
        hl_group = "PearDiffContext",
      })
    end
  end
end

---Open the floating peek card for the current buffer's whisper.
---@param bufnr? integer
---@param on_escalate? fun(bufnr: integer, suggestion: table)
function M.peek(bufnr, on_escalate)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local sug = active[bufnr]
  if not sug then
    vim.notify("pear: no active whisper in this buffer (press " .. ((config.options.keymaps and config.options.keymaps.review) or "<leader>pr") .. " to review)", vim.log.levels.INFO)
    return
  end

  close_peek()

  local lines = {}
  local marks = {} -- { row (0-based), kind }

  local title = string.format(" 🍐 pear · %s · L%d ", sug.provider or "ai", sug.line or 1)
  table.insert(lines, sug.summary or "Suggestion")
  table.insert(marks, { row = 0, kind = "title" })
  table.insert(lines, "")

  for _, l in ipairs(vim.split(sug.explanation or "", "\n", { plain = true })) do
    table.insert(lines, l)
  end

  if sug.replace and type(sug.replace.lines) == "table" then
    local diff_lines, diff_hls = M.build_real_diff(bufnr, sug.replace)
    if #diff_lines > 0 then
      table.insert(lines, "")
      local base_row = #lines
      for _, dl in ipairs(diff_lines) do
        table.insert(lines, dl)
      end
      for _, h in ipairs(diff_hls) do
        table.insert(marks, { row = base_row + h.idx, kind = h.kind })
      end
    end
  end

  table.insert(lines, "")
  local footer = sug.replace and "[a] Apply   [s] Sidecar   [x] Dismiss   [q] Close" or "[s] Sidecar   [x] Dismiss   [q] Close"
  table.insert(lines, footer)
  table.insert(marks, { row = #lines - 1, kind = "footer" })

  local wcfg = config.options.ui.whisper
  local max_w = math.min(wcfg.max_float_width or 88, vim.o.columns - 6)
  local width = 48
  for _, l in ipairs(lines) do
    width = math.max(width, math.min(max_w, vim.fn.strdisplaywidth(l) + 2))
  end
  local height = math.min(#lines, math.max(6, vim.o.lines - 8))

  peek_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[peek_buf].bufhidden = "wipe"
  vim.bo[peek_buf].filetype = "pear_peek"
  vim.api.nvim_buf_set_lines(peek_buf, 0, -1, false, lines)

  -- Apply full-line diff & card highlights
  for _, m in ipairs(marks) do
    local line_len = #(lines[m.row + 1] or "")
    if m.kind == "title" then
      vim.api.nvim_buf_set_extmark(peek_buf, PEEK_NS, m.row, 0, {
        end_col = line_len,
        hl_group = "PearPeekTitle",
      })
    elseif m.kind == "footer" then
      vim.api.nvim_buf_set_extmark(peek_buf, PEEK_NS, m.row, 0, {
        end_col = line_len,
        hl_group = "PearPeekFooter",
      })
    elseif m.kind == "header" then
      vim.api.nvim_buf_set_extmark(peek_buf, PEEK_NS, m.row, 0, {
        end_col = line_len,
        hl_group = "PearDiffHeader",
      })
    elseif m.kind == "add" then
      vim.api.nvim_buf_set_extmark(peek_buf, PEEK_NS, m.row, 0, {
        line_hl_group = "PearDiffAdd",
      })
      vim.api.nvim_buf_set_extmark(peek_buf, PEEK_NS, m.row, 0, {
        end_col = math.min(11, line_len),
        hl_group = "PearDiffAddSign",
      })
    elseif m.kind == "del" then
      vim.api.nvim_buf_set_extmark(peek_buf, PEEK_NS, m.row, 0, {
        line_hl_group = "PearDiffDelete",
      })
      vim.api.nvim_buf_set_extmark(peek_buf, PEEK_NS, m.row, 0, {
        end_col = math.min(11, line_len),
        hl_group = "PearDiffDelSign",
      })
    elseif m.kind == "ctx" then
      vim.api.nvim_buf_set_extmark(peek_buf, PEEK_NS, m.row, 0, {
        end_col = math.min(11, line_len),
        hl_group = "PearDiffContext",
      })
    end
  end

  vim.bo[peek_buf].modifiable = false

  peek_win = vim.api.nvim_open_win(peek_buf, true, {
    relative = "cursor",
    row = 1,
    col = 0,
    width = width,
    height = height,
    style = "minimal",
    border = wcfg.border or "rounded",
    title = title,
    title_pos = "left",
  })
  vim.wo[peek_win].wrap = false
  vim.wo[peek_win].cursorline = false

  local kopts = { buffer = peek_buf, silent = true, nowait = true }
  vim.keymap.set("n", "q", close_peek, kopts)
  vim.keymap.set("n", "<Esc>", close_peek, kopts)
  vim.keymap.set("n", "x", function()
    M.clear(bufnr)
  end, kopts)
  vim.keymap.set("n", "a", function()
    close_peek()
    M.apply(bufnr)
  end, kopts)
  vim.keymap.set("n", "s", function()
    close_peek()
    if on_escalate then
      on_escalate(bufnr, sug)
    end
  end, kopts)
end

return M
