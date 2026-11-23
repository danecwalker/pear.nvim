-- Run with: nvim --headless -u NONE --cmd "set rtp+=." -l tests/minimal_test.lua

local function assert_eq(actual, expected, msg)
  if actual ~= expected then
    error(string.format("%s: expected %s, got %s", msg or "assertion failed", vim.inspect(expected), vim.inspect(actual)))
  end
end

local pear = require("pear")
local prompt = require("pear.prompt")
local whisper = require("pear.ui.whisper")
local sidecar = require("pear.ui.sidecar")
local context = require("pear.context")
local providers = require("pear.providers")

-- 1. Setup
pear.setup({
  mode = "quiet", -- don't spawn background CLIs during unit tests
})

-- 2. Prompt JSON parsing (whisper)
local parsed, err = prompt.parse_whisper([[
Here is the review:
```json
{
  "noop": false,
  "line": 2,
  "severity": "warn",
  "summary": "use constant-time compare",
  "explanation": "Avoid timing attacks on bearer tokens.",
  "replace": {
    "start_line": 2,
    "end_line": 2,
    "lines": ["    if subtle.ConstantTimeCompare(a, b) == 1 {"]
  }
}
```
]])
assert_eq(err, nil, "parse_whisper error")
assert_eq(parsed.noop, false, "parsed.noop")
assert_eq(parsed.line, 2, "parsed.line")
assert_eq(parsed.replace.start_line, 2, "replace.start_line")

local noop_res, noop_err = prompt.parse_whisper('{"noop": true}')
assert_eq(noop_err, nil, "parse_whisper noop err")
assert_eq(noop_res.noop, true, "parse_whisper noop flag")

-- 3. Sidecar patch extraction
local cleaned, patch = prompt.parse_sidecar([[
Looks good, just guard nil first.

```pear-patch
{"start_line": 2, "end_line": 2, "lines": ["    if x != nil {"]}
```
]])
assert_eq(cleaned, "Looks good, just guard nil first.", "sidecar cleaned text")
assert_eq(patch.start_line, 2, "sidecar patch start_line")

-- 4. Context collection + Whisper extmark + Patch apply
local buf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_set_current_buf(buf)
vim.bo[buf].filetype = "go"
vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
  "func check(a, b []byte) bool {",
  "    if string(a) == string(b) {",
  "        return true",
  "    }",
  "    return false",
  "}",
})
vim.api.nvim_win_set_cursor(0, { 2, 0 })

local ctx = context.collect(buf, { include_diagnostics = false, include_git_diff = false })
assert_eq(ctx.cursor_line, 2, "ctx.cursor_line")
assert(ctx.code:find(">   2 |", 1, true), "cursor marker present in context")

parsed.provider = "claude"
whisper.show(buf, parsed)
assert(whisper.get(buf) ~= nil, "whisper active")
assert(pear.status():find("🍐", 1, true), "statusline contains pear icon")

-- 4b. Peek floating card renders real unified diff with line numbers & DiffAdd/DiffDelete
whisper.peek(buf)
local peek_buf = vim.api.nvim_get_current_buf()
local peek_lines = vim.api.nvim_buf_get_lines(peek_buf, 0, -1, false)
local peek_text = table.concat(peek_lines, "\n")
assert(peek_text:find("@@ %-1,", 1), "peek card contains unified diff hunk header")
assert(peek_text:find("   2  %- │", 1), "peek card contains deleted line with buffer line number")
assert(peek_text:find("   2  %+ │", 1), "peek card contains added line with buffer line number")
local peek_ns = vim.api.nvim_get_namespaces().pear_peek
local peek_marks = vim.api.nvim_buf_get_extmarks(peek_buf, peek_ns, 0, -1, { details = true })
local has_add, has_del = false, false
for _, m in ipairs(peek_marks) do
  if m[4].line_hl_group == "PearDiffAdd" then has_add = true end
  if m[4].line_hl_group == "PearDiffDelete" then has_del = true end
end
assert(has_add and has_del, "peek card applies full-line DiffAdd and DiffDelete highlights")

local applied = whisper.apply(buf)
assert_eq(applied, true, "whisper.apply")
local updated_line = vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1]
assert_eq(updated_line, "    if subtle.ConstantTimeCompare(a, b) == 1 {", "buffer line patched")
assert_eq(whisper.get(buf), nil, "whisper cleared after apply")

-- 5. Sidecar open / escalate / real diff highlights / close
-- Restore original line 2 so escalate computes a non-empty diff
vim.api.nvim_buf_set_lines(buf, 1, 2, false, { "    if string(a) == string(b) {" })
sidecar.escalate(buf, parsed)
assert_eq(sidecar.is_open(), true, "sidecar opened on escalate")
local side_buf = vim.api.nvim_get_current_buf()
local side_text = table.concat(vim.api.nvim_buf_get_lines(side_buf, 0, -1, false), "\n")
assert(side_text:find("@@ %-1,", 1), "sidecar contains unified diff hunk header")
assert(side_text:find("   2  %- │", 1), "sidecar contains deleted line with line number")
assert(side_text:find("   2  %+ │", 1), "sidecar contains added line with line number")
local side_ns = vim.api.nvim_get_namespaces().pear_sidecar
local side_marks = vim.api.nvim_buf_get_extmarks(side_buf, side_ns, 0, -1, { details = true })
local s_add, s_del = false, false
for _, m in ipairs(side_marks) do
  if m[4].line_hl_group == "PearDiffAdd" then s_add = true end
  if m[4].line_hl_group == "PearDiffDelete" then s_del = true end
end
assert(s_add and s_del, "sidecar applies full-line DiffAdd and DiffDelete highlights")
sidecar.close()
assert_eq(sidecar.is_open(), false, "sidecar closed")

-- 6. Provider auto-detection + model/effort discovery & statusline/sidecar display
local resolved = providers.resolve()
assert(resolved ~= nil, "at least one local provider detected on this machine")
pear.set_model("sonnet")
pear.set_effort("medium")
local cfg = require("pear.config").options.providers[resolved.name]
assert_eq(cfg.model, "sonnet", "set_model updates active provider")
assert_eq(cfg.effort, "medium", "set_effort updates active provider")

local status_str = pear.status()
assert(status_str:find("sonnet", 1, true), "statusline shows active model: " .. status_str)
assert(status_str:find("medium", 1, true), "statusline shows active effort: " .. status_str)
assert(not status_str:find("·", 1, true), "statusline has no cdot: " .. status_str)

sidecar.open(buf)
local sb = vim.api.nvim_get_current_buf()
local side_header = table.concat(vim.api.nvim_buf_get_lines(sb, 0, 5, false), "\n")
assert(side_header:find("sonnet medium", 1, true), "sidecar header shows active model and effort")
sidecar.close()

-- Codex cache discovery sanity
local codex = providers.get("codex")
if codex and codex.is_available() then
  local efforts = codex.list_efforts({})
  assert(#efforts >= 3, "codex exposes supported reasoning efforts")
end

-- Agy effort switching strips "(Medium)" from display and updates cleanly
local agy = providers.get("agy")
if agy and agy.is_available() then
  pear.set_provider("agy")
  pear.set_effort("high")
  local p = pear.status_parts()
  assert(not p.model:find("%(", 1), "agy model display has no embedded effort parens: " .. p.model)
  assert_eq(p.effort, "high", "agy effort updated to high")
end

print("ALL PEAR TESTS PASSED (status: " .. status_str .. ")")
