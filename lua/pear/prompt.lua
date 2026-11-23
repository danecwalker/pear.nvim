local M = {}

local WHISPER_SYSTEM = [[You are pear, a concise senior-engineer pair programmer inside Neovim.
You silently review the developer's current buffer around their cursor (`>` marks the active line).
ONLY speak up if you spot a genuine bug, edge case, security issue, race condition, or clearly better idiomatic fix.
Do NOT nitpick formatting, naming taste, or style. If the code looks fine, return {"noop": true}.

Respond with STRICT JSON ONLY (no prose outside JSON):
{
  "noop": false,
  "line": <1-based line number>,
  "severity": "hint" | "warn" | "error",
  "summary": "<short <= 65 char summary for EOL virtual text>",
  "explanation": "<2-4 concise sentences explaining why>",
  "replace": {
    "start_line": <1-based inclusive start line>,
    "end_line": <1-based inclusive end line>,
    "lines": ["<replacement line 1>", "..."]
  }
}
Omit "replace" if no concrete patch is needed.]]

local SIDECAR_SYSTEM = [[You are pear, a pragmatic pair programmer inside a Neovim sidecar split.
Keep answers concise, direct, and terminal-friendly (markdown with short code blocks).
When proposing a concrete edit to the active buffer, include a fenced ```pear-patch JSON block at the end:
```pear-patch
{"start_line": 14, "end_line": 14, "lines": ["    replacement line"]}
```
Only include ```pear-patch when the user would benefit from one-keystroke apply.]]

---@param ctx table
---@return string
function M.build_whisper(ctx)
  local parts = {
    WHISPER_SYSTEM,
    "",
    string.format("File: %s (filetype: %s, cursor: line %d)", ctx.relpath, ctx.filetype, ctx.cursor_line),
    "",
    "Buffer excerpt:",
    "```" .. (ctx.filetype or ""),
    ctx.code,
    "```",
  }

  if ctx.diagnostics and #ctx.diagnostics > 0 then
    table.insert(parts, "")
    table.insert(parts, "LSP Diagnostics:")
    for _, d in ipairs(ctx.diagnostics) do
      table.insert(parts, "- " .. d)
    end
  end

  if ctx.git_diff and ctx.git_diff ~= "" then
    table.insert(parts, "")
    table.insert(parts, "Recent git diff:")
    table.insert(parts, "```diff")
    table.insert(parts, ctx.git_diff)
    table.insert(parts, "```")
  end

  return table.concat(parts, "\n")
end

---@param ctx table
---@param history table[]
---@param question string
---@return string
function M.build_sidecar(ctx, history, question)
  local parts = {
    SIDECAR_SYSTEM,
    "",
    string.format("Active file: %s (filetype: %s, cursor: line %d)", ctx.relpath, ctx.filetype, ctx.cursor_line),
    "```" .. (ctx.filetype or ""),
    ctx.code,
    "```",
  }

  if ctx.diagnostics and #ctx.diagnostics > 0 then
    table.insert(parts, "")
    table.insert(parts, "Diagnostics: " .. table.concat(ctx.diagnostics, " | "))
  end

  if history and #history > 0 then
    table.insert(parts, "")
    table.insert(parts, "Conversation so far:")
    local start_idx = math.max(1, #history - 7)
    for i = start_idx, #history do
      local msg = history[i]
      table.insert(parts, string.format("[%s]: %s", msg.role, msg.text))
    end
  end

  table.insert(parts, "")
  table.insert(parts, "Developer: " .. question)
  return table.concat(parts, "\n")
end

---Find the first balanced JSON object in `str`, respecting JSON string literals.
---@param str string
---@return string|nil
local function extract_json_object(str)
  local start_idx = str:find("{", 1, true)
  if not start_idx then
    return nil
  end
  local depth = 0
  local in_str = false
  local escaped = false
  for i = start_idx, #str do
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
          return str:sub(start_idx, i)
        end
      end
    end
  end
  return nil
end

---Extract and decode the first JSON object from model output.
---@param raw string
---@return table|nil, string|nil
function M.parse_whisper(raw)
  if not raw or raw == "" then
    return nil, "empty response"
  end

  local fenced = raw:match("```json%s*(.-)%s*```") or raw:match("```%s*(.-)%s*```")
  local candidate = extract_json_object(fenced or raw) or extract_json_object(raw)

  if not candidate then
    return nil, "no JSON object found in response"
  end

  local ok, decoded = pcall(vim.json.decode, candidate)
  if not ok or type(decoded) ~= "table" then
    return nil, "invalid JSON: " .. tostring(decoded)
  end

  if decoded.noop == true then
    return { noop = true }, nil
  end

  if type(decoded.summary) ~= "string" or decoded.summary == "" then
    return nil, "missing summary field"
  end

  decoded.line = tonumber(decoded.line) or (decoded.replace and tonumber(decoded.replace.start_line)) or 1
  decoded.severity = decoded.severity or "hint"
  decoded.explanation = decoded.explanation or decoded.summary

  if decoded.replace and type(decoded.replace) == "table" then
    local s = tonumber(decoded.replace.start_line)
    local e = tonumber(decoded.replace.end_line)
    if not s or not e or type(decoded.replace.lines) ~= "table" then
      decoded.replace = nil
    else
      decoded.replace.start_line = s
      decoded.replace.end_line = e
    end
  end

  return decoded, nil
end

---Extract optional ```pear-patch block from a sidecar markdown response.
---@param raw string
---@return string, table|nil
function M.parse_sidecar(raw)
  if not raw then
    return "", nil
  end
  local fenced = raw:match("```pear%-patch%s*(.-)%s*```")
  local patch_json = fenced and extract_json_object(fenced)
  local patch = nil
  if patch_json then
    local ok, decoded = pcall(vim.json.decode, patch_json)
    if ok and type(decoded) == "table" and tonumber(decoded.start_line) and tonumber(decoded.end_line) and type(decoded.lines) == "table" then
      patch = {
        start_line = tonumber(decoded.start_line),
        end_line = tonumber(decoded.end_line),
        lines = decoded.lines,
      }
    end
  end
  local cleaned = raw:gsub("```pear%-patch.-```", ""):gsub("%s+$", "")
  return cleaned, patch
end

return M
