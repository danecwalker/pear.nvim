local M = {}

local function format_diff(stdout)
  if not stdout or stdout == "" then
    return nil
  end
  local lines = vim.split(stdout, "\n", { plain = true })
  if #lines > 80 then
    lines = vim.list_slice(lines, 1, 80)
    table.insert(lines, "... (diff truncated)")
  end
  return table.concat(lines, "\n")
end

local function get_git_diff_async(filepath, cb)
  if not filepath or filepath == "" then
    cb(nil)
    return
  end
  local dir = vim.fn.fnamemodify(filepath, ":h")
  vim.system(
    { "git", "-C", dir, "diff", "--unified=2", "--", filepath },
    { text = true, timeout = 2000 },
    function(res)
      vim.schedule(function()
        if res and res.code == 0 then
          cb(format_diff(res.stdout))
        else
          cb(nil)
        end
      end)
    end
  )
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

---Check whether `line` (1-based) in `bufnr` has an ERROR diagnostic.
---@param bufnr integer
---@param line integer
---@return boolean
function M.has_error_at_line(bufnr, line)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return false
  end
  local diags = vim.diagnostic.get(bufnr, {
    lnum = math.max(0, line - 1),
    severity = vim.diagnostic.severity.ERROR,
  })
  return diags ~= nil and #diags > 0
end

local function build_base(bufnr, opts)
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

  local start_line, end_line
  local selection = opts.range
  if selection and selection[1] and selection[2] then
    start_line = math.max(1, math.min(selection[1], selection[2]))
    end_line = math.min(total, math.max(selection[1], selection[2]))
  else
    local half = math.floor(max_lines / 2)
    start_line = math.max(1, cursor_line - half)
    end_line = math.min(total, start_line + max_lines - 1)
    start_line = math.max(1, end_line - max_lines + 1)
  end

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
    is_selection = selection ~= nil,
    raw_lines = raw_lines,
    code = table.concat(numbered, "\n"),
    diagnostics = opts.include_diagnostics and get_diagnostics(bufnr, start_line, end_line) or {},
    git_diff = nil,
  }
end

---Collect focused context synchronously (never blocks on git diff).
---@param bufnr integer
---@param opts? { max_context_lines?: integer, include_diagnostics?: boolean, range?: integer[] }
---@return table|nil
function M.collect(bufnr, opts)
  return build_base(bufnr, opts)
end

---Collect focused context asynchronously, including non-blocking `git diff`.
---@param bufnr integer
---@param opts? { max_context_lines?: integer, include_diagnostics?: boolean, include_git_diff?: boolean, range?: integer[] }
---@param cb fun(ctx: table|nil)
function M.collect_async(bufnr, opts, cb)
  opts = opts or {}
  local ctx = build_base(bufnr, opts)
  if not ctx then
    vim.schedule(function()
      cb(nil)
    end)
    return
  end
  if not opts.include_git_diff or ctx.filepath == "" then
    vim.schedule(function()
      cb(ctx)
    end)
    return
  end
  get_git_diff_async(ctx.filepath, function(diff)
    ctx.git_diff = diff
    cb(ctx)
  end)
end

return M
