local M = {}

local function get_git_diff(filepath)
  if not filepath or filepath == "" then
    return nil
  end
  local dir = vim.fn.fnamemodify(filepath, ":h")
  local res = vim.system(
    { "git", "-C", dir, "diff", "--unified=2", "--", filepath },
    { text = true }
  ):wait(1500)
  if res and res.code == 0 and res.stdout and res.stdout ~= "" then
    local lines = vim.split(res.stdout, "\n", { plain = true })
    if #lines > 80 then
      lines = vim.list_slice(lines, 1, 80)
      table.insert(lines, "... (diff truncated)")
    end
    return table.concat(lines, "\n")
  end
  return nil
end

local function get_diagnostics(bufnr, start_line, end_line)
  local diags = vim.diagnostic.get(bufnr)
  if not diags or #diags == 0 then
    return {}
  end
  local sev_names = {
    [vim.diagnostic.severity.ERROR] = "ERROR",
    [vim.diagnostic.severity.WARN] = "WARN",
    [vim.diagnostic.severity.INFO] = "INFO",
    [vim.diagnostic.severity.HINT] = "HINT",
  }
  local out = {}
  for _, d in ipairs(diags) do
    local lnum = d.lnum + 1
    if lnum >= start_line and lnum <= end_line then
      table.insert(out, string.format("L%d [%s]: %s", lnum, sev_names[d.severity] or "INFO", d.message))
    end
  end
  return out
end

---Collect focused context around the cursor in `bufnr`.
---@param bufnr integer
---@param opts? { max_context_lines?: integer, include_diagnostics?: boolean, include_git_diff?: boolean }
---@return table|nil
function M.collect(bufnr, opts)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return nil
  end
  opts = opts or {}
  local max_lines = opts.max_context_lines or 120
  local total = vim.api.nvim_buf_line_count(bufnr)
  if total == 0 then
    return nil
  end

  local win = vim.fn.bufwinid(bufnr)
  local cursor_line = 1
  if win ~= -1 then
    cursor_line = vim.api.nvim_win_get_cursor(win)[1]
  end

  local half = math.floor(max_lines / 2)
  local start_line = math.max(1, cursor_line - half)
  local end_line = math.min(total, start_line + max_lines - 1)
  start_line = math.max(1, end_line - max_lines + 1)

  local raw_lines = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, end_line, false)
  local numbered = {}
  for i, line in ipairs(raw_lines) do
    local lnum = start_line + i - 1
    local marker = (lnum == cursor_line) and ">" or " "
    table.insert(numbered, string.format("%s%4d | %s", marker, lnum, line))
  end

  local filepath = vim.api.nvim_buf_get_name(bufnr)
  local relpath = filepath ~= "" and vim.fn.fnamemodify(filepath, ":.") or "[No Name]"
  local filetype = vim.bo[bufnr].filetype or ""

  return {
    bufnr = bufnr,
    filepath = filepath,
    relpath = relpath,
    filetype = filetype,
    cursor_line = cursor_line,
    start_line = start_line,
    end_line = end_line,
    total_lines = total,
    code = table.concat(numbered, "\n"),
    diagnostics = opts.include_diagnostics and get_diagnostics(bufnr, start_line, end_line) or {},
    git_diff = opts.include_git_diff and get_git_diff(filepath) or nil,
  }
end

return M
