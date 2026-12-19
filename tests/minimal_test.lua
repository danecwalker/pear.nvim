-- Run with: nvim --headless -u NONE --cmd "set rtp+=." -l tests/minimal_test.lua

local function assert_eq(actual, expected, msg)
  if actual ~= expected then
    error(string.format("%s: expected %s, got %s", msg or "assertion failed", vim.inspect(expected), vim.inspect(actual)))
  end
end

local pear = require("pear")
local prompt = require("pear.prompt")
local patch_util = require("pear.patch")
local sidecar = require("pear.ui.sidecar")
local context = require("pear.context")
local providers = require("pear.providers")

-- 1. Setup (no mode/whisper; disable real state persistence during tests)
pear.setup({ persist = false })
assert_eq(require("pear.config").defaults.mode, nil, "no mode option")
assert_eq(require("pear.config").defaults.ui.whisper, nil, "no whisper ui option")

-- 2. Sidecar patch extraction (including stray braces before JSON)
local cleaned, patch = prompt.parse_sidecar([[
Looks good, just guard nil first.

```pear-patch
Note {ignored}
{"start_line": 2, "end_line": 2, "lines": ["    if subtle.ConstantTimeCompare(a, b) == 1 {"]}
```
]])
assert_eq(cleaned, "Looks good, just guard nil first.", "sidecar cleaned text")
assert_eq(patch.start_line, 2, "sidecar patch start_line")

-- 3. Context collection (cursor + visual selection)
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

local ctx = context.collect(buf, { include_diagnostics = false })
assert_eq(ctx.cursor_line, 2, "ctx.cursor_line")
assert(ctx.code:find(">   2 |", 1, true), "cursor marker present in context")

local rctx = context.collect(buf, { range = { 2, 4 }, include_diagnostics = false })
assert_eq(rctx.is_selection, true, "range context marks is_selection")
assert_eq(rctx.start_line, 2, "range start_line")
assert_eq(rctx.end_line, 4, "range end_line")

-- 4. Unified diff build + safe patch apply (exact, shifted, stale refusal)
local dlines, dhls = patch_util.build_diff(buf, patch)
local dtext = table.concat(dlines, "\n")
assert(dtext:find("@@ %-1,", 1), "unified diff hunk header")
assert(dtext:find("   2  %- │", 1), "deleted line with line number")
assert(dtext:find("   2  %+ │", 1), "added line with line number")
local has_add, has_del = false, false
for _, h in ipairs(dhls) do
  if h.kind == "add" then has_add = true end
  if h.kind == "del" then has_del = true end
end
assert(has_add and has_del, "diff highlights include add and del")

local sbuf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_lines(sbuf, 0, -1, false, { "a", "target_line", "c" })
local safe_patch = patch_util.snapshot(sbuf, { start_line = 2, end_line = 2, lines = { "new_line" } })
vim.api.nvim_buf_set_lines(sbuf, 0, 0, false, { "header" })
local ok_shift, err_shift = patch_util.apply(sbuf, safe_patch)
assert_eq(ok_shift, true, "shifted patch re-anchored: " .. tostring(err_shift))
assert_eq(vim.api.nvim_buf_get_lines(sbuf, 2, 3, false)[1], "new_line", "shifted target updated")

local stale_patch = patch_util.snapshot(sbuf, { start_line = 3, end_line = 3, lines = { "bad_overwrite" } })
vim.api.nvim_buf_set_lines(sbuf, 2, 3, false, { "user_edited_this" })
local ok_stale, _ = patch_util.apply(sbuf, stale_patch)
assert_eq(ok_stale, false, "stale patch refused")
assert_eq(vim.api.nvim_buf_get_lines(sbuf, 2, 3, false)[1], "user_edited_this", "user edit preserved")

-- 5. Provider detection + clean statusline (no quiet/whisper)
local resolved = providers.resolve()
assert(resolved ~= nil, "at least one local provider detected")
pear.set_provider("claude")
pear.set_model("sonnet")
pear.set_effort("medium")

local status_str = pear.status()
assert(status_str:find("sonnet", 1, true), "statusline shows active model: " .. status_str)
assert(status_str:find("medium", 1, true), "statusline shows active effort: " .. status_str)
assert(not status_str:find("quiet", 1, true), "statusline has no quiet: " .. status_str)
assert(not status_str:find("whisper", 1, true), "statusline has no whisper: " .. status_str)
assert(not status_str:find("·", 1, true), "statusline has no cdot: " .. status_str)

-- 6. Concept A floating chat: single-pane default, preview toggle, clean title & prompt bar
vim.o.columns = 120
vim.o.lines = 36
sidecar.open(buf)
assert_eq(sidecar.is_open(), true, "floating chat open")
assert_eq(#vim.api.nvim_list_wins(), 3, "Concept A opens single-pane (editor + chat + prompt)")
assert_eq(vim.bo[vim.api.nvim_get_current_buf()].filetype, "pear_prompt", "prompt bar focused on open")
local sb = nil
local cw = nil
for _, w in ipairs(vim.api.nvim_list_wins()) do
  local b = vim.api.nvim_win_get_buf(w)
  if vim.api.nvim_buf_get_name(b):match("pear://sidecar") then
    sb = b
    cw = w
    break
  end
end
assert(sb ~= nil and cw ~= nil, "pear://sidecar buffer and window exist")
local wcfg = vim.api.nvim_win_get_config(cw)
local title_flat = ""
if type(wcfg.title) == "table" then
  for _, ch in ipairs(wcfg.title) do
    title_flat = title_flat .. ch[1]
  end
elseif type(wcfg.title) == "string" then
  title_flat = wcfg.title
end
assert(title_flat:find("pear", 1, true), "title shows pear")
assert(title_flat:find("sonnet", 1, true), "title shows active model: " .. title_flat)
assert(title_flat:find("medium", 1, true), "title shows active effort: " .. title_flat)

-- Empty state shows calm Ask line without meta/### headers
local empty_text = table.concat(vim.api.nvim_buf_get_lines(sb, 0, -1, false), "\n")
assert(empty_text:find("Ask ", 1, true), "empty state shows calm prompt hint")
assert(not empty_text:find("###", 1, true), "no noisy markdown headers")

-- Toggling preview opens right pane (4 windows total) and toggling back returns to 3
sidecar.toggle_preview()
assert_eq(#vim.api.nvim_list_wins(), 4, "preview toggle opens right context pane")
sidecar.toggle_preview()
assert_eq(#vim.api.nvim_list_wins(), 3, "preview toggle closes right context pane")

sidecar.close()
assert_eq(sidecar.is_open(), false, "floating chat closed")
assert_eq(#vim.api.nvim_list_wins(), 1, "all float windows closed")

-- 7. Agent detection covers all 8 providers cleanly
local detected = providers.detect_all()
assert(#detected >= 8, "detect_all covers all 8 providers")
for _, d in ipairs(detected) do
  if not d.available then
    assert(d.configured == false, "unavailable provider is not marked configured: " .. d.name)
  end
end

-- 8. Persistence round-trip using an isolated temp state file
local tmp_state = vim.fn.tempname() .. ".json"
pear.setup({ persist = true, state_path = tmp_state })
pear.set_provider("codex")
pear.set_model("o3")
pear.set_effort("high")
-- Reset options via fresh setup and confirm state restores automatically
pear.setup({ persist = true, state_path = tmp_state, provider = "auto" })
assert_eq(require("pear.config").options.provider, "codex", "restored provider")
assert_eq(require("pear.config").options.providers.codex.model, "o3", "restored model")
assert_eq(require("pear.config").options.providers.codex.effort, "high", "restored effort")
-- Unavailable persisted provider falls back cleanly to auto
require("pear.state").save_provider("nonexistent_cli", tmp_state)
pear.setup({ persist = true, state_path = tmp_state })
assert_eq(require("pear.config").options.provider, "auto", "unavailable provider falls back to auto")
vim.fn.delete(tmp_state)

print("ALL PEAR TESTS PASSED (status: " .. status_str .. ")")
