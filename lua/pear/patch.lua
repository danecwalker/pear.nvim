-- Safe patch snapshotting, fuzzy re-anchoring, and unified diff rendering.
local M = {}

---Snapshot original buffer lines for safe patch verification later.
---@param bufnr integer
---@param replace table
---@return table
function M.snapshot(bufnr, replace)
  if not replace or not vim.api.nvim_buf_is_valid(bufnr) then
    return replace
  end
  local total = vim.api.nvim_buf_line_count(bufnr)
  local s = math.max(1, math.min(total + 1, tonumber(replace.start_line) or 1))
  local e = math.max(s - 1, math.min(total, tonumber(replace.end_line) or s))
  replace.orig_lines = vim.api.nvim_buf_get_lines(bufnr, s - 1, e, false)
  return replace
end

local function lines_equal(a, b)
  if #a ~= #b then
    return false
  end
  for i = 1, #a do
    if a[i] ~= b[i] then
      return false
    end
  end
  return true
end

---Locate the target line range for `replace`, checking `orig_lines` if snapshotted.
---@param bufnr integer
---@param replace table
---@return integer|nil, integer|nil, string|nil
local function resolve_range(bufnr, replace)
  local total = vim.api.nvim_buf_line_count(bufnr)
  local s = math.max(1, math.min(total + 1, tonumber(replace.start_line) or 1))
  local e = math.max(s - 1, math.min(total, tonumber(replace.end_line) or s))
  local orig = replace.orig_lines
  if type(orig) ~= "table" or #orig == 0 then
    return s, e, nil
  end

  local cur = vim.api.nvim_buf_get_lines(bufnr, s - 1, e, false)
  if lines_equal(cur, orig) then
    return s, e, nil
  end

  -- Fuzzy re-anchor within ±25 lines if lines were inserted/removed above.
  local span = #orig
  local lo = math.max(1, s - 25)
  local hi = math.min(total - span + 1, s + 25)
  local best_s, best_dist = nil, math.huge
  for cand = lo, hi do
    local slice = vim.api.nvim_buf_get_lines(bufnr, cand - 1, cand - 1 + span, false)
    if lines_equal(slice, orig) then
      local dist = math.abs(cand - s)
      if dist < best_dist then
        best_dist = dist
        best_s = cand
      end
    end
  end
  if best_s then
    return best_s, best_s + span - 1, nil
  end

  return nil, nil, "buffer changed since patch was generated (refusing to overwrite)"
end

---Apply a replacement patch (`{ start_line, end_line, lines, orig_lines? }`) to `bufnr`.
---@param bufnr integer
---@param replace table
---@return boolean, string|nil
function M.apply(bufnr, replace)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return false, "buffer is no longer valid"
  end
  if not replace or type(replace.lines) ~= "table" then
    return false, "no replacement lines in patch"
  end
  local s, e, rerr = resolve_range(bufnr, replace)
  if not s then
    return false, rerr
  end

  vim.api.nvim_buf_set_lines(bufnr, s - 1, e, false, replace.lines)
  return true, nil
end

---Build a real unified diff (with buffer line numbers and highlight specs) for a replace patch.
---@param bufnr integer
---@param replace table
---@return string[], table[]
function M.build_diff(bufnr, replace)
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
  local hl_specs = {}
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
function M.apply_highlights(target_buf, ns, base_row, diff_lines, diff_hls)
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

return M
