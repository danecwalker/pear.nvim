local M = {}

local SIDECAR_SYSTEM = [[You are pear, a pragmatic pair programmer inside a Neovim chat window.
Keep answers concise, direct, and terminal-friendly (markdown with short code blocks).
When proposing a concrete edit to the active buffer, include a fenced ```pear-patch JSON block at the end:
```pear-patch
{"start_line": 14, "end_line": 14, "lines": ["    replacement line"]}
```
Only include ```pear-patch when the user would benefit from one-keystroke apply.]]

---@param ctx table
---@param history table[]
---@param question string
---@return string
function M.build_sidecar(ctx, history, question)
  local label = ctx.is_selection
      and string.format("Selected lines L%d-L%d:", ctx.start_line, ctx.end_line)
    or "Active file excerpt:"
  local parts = {
    SIDECAR_SYSTEM,
    "",
    string.format("Active file: %s (filetype: %s, cursor: line %d)", ctx.relpath, ctx.filetype, ctx.cursor_line),
    label,
    "```" .. (ctx.filetype or ""),
    ctx.code,
    "```",
  }

  if ctx.diagnostics and #ctx.diagnostics > 0 then
    table.insert(parts, "")
    table.insert(parts, "Diagnostics: " .. table.concat(ctx.diagnostics, " | "))
  end

  if ctx.git_diff and ctx.git_diff ~= "" then
    table.insert(parts, "")
    table.insert(parts, "Recent git diff:")
    table.insert(parts, "```diff")
    table.insert(parts, ctx.git_diff)
    table.insert(parts, "```")
  end

  if history and #history > 0 then
    table.insert(parts, "")
    table.insert(parts, "Conversation so far:")
    local start_idx = math.max(1, #history - 9)
    for i = start_idx, #history do
      local msg = history[i]
      table.insert(parts, string.format("[%s]: %s", msg.role, msg.text))
    end
  end

  table.insert(parts, "")
  table.insert(parts, "Developer: " .. question)
  return table.concat(parts, "\n")
end

---Collect all top-level balanced JSON objects in `str`, respecting string literals.
---@param str string
---@return string[]
local function extract_json_objects(str)
  local found = {}
  local pos = 1
  local len = #str
  while pos <= len do
    local start_idx = str:find("{", pos, true)
    if not start_idx then
      break
    end
    local depth = 0
    local in_str = false
    local escaped = false
    local closed = nil
    for i = start_idx, len do
      local ch = str:sub(i, i)
      if in_str then
        if escaped then
          escaped = false
        elseif ch == "\\" then
          escaped = true
        elseif ch == '"' then
          in_str = false
        end
      else
        if ch == '"' then
          in_str = true
        elseif ch == "{" then
          depth = depth + 1
        elseif ch == "}" then
          depth = depth - 1
          if depth == 0 then
            closed = i
            break
          end
        end
      end
    end
    if closed then
      table.insert(found, str:sub(start_idx, closed))
      pos = closed + 1
    else
      pos = start_idx + 1
    end
  end
  return found
end

local function decode_best(str, predicate)
  local candidates = extract_json_objects(str)
  local first_table = nil
  for _, cand in ipairs(candidates) do
    local ok, decoded = pcall(vim.json.decode, cand)
    if ok and type(decoded) == "table" then
      if not first_table then
        first_table = decoded
      end
      if not predicate or predicate(decoded) then
        return decoded
      end
    end
  end
  return first_table
end

---Extract optional ```pear-patch block from a sidecar markdown response.
---@param raw string
---@return string, table|nil
function M.parse_sidecar(raw)
  if not raw then
    return "", nil
  end
  local fenced = raw:match("```pear%-patch%s*(.-)%s*```")
  local is_patch = function(t)
    return tonumber(t.start_line) ~= nil and tonumber(t.end_line) ~= nil and type(t.lines) == "table"
  end
  local decoded = fenced and decode_best(fenced, is_patch)
  local patch = nil
  if decoded and is_patch(decoded) then
    patch = {
      start_line = tonumber(decoded.start_line),
      end_line = tonumber(decoded.end_line),
      lines = decoded.lines,
    }
  end
  local cleaned = raw:gsub("```pear%-patch.-```", ""):gsub("%s+$", "")
  return cleaned, patch
end

return M
