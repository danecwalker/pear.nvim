local M = {}

---@class PearConfig
M.defaults = {
  -- "auto" picks the first available CLI in `provider_order`, or set explicitly:
  -- "claude" | "codex" | "agy" | "opencode" | "grok" | "copilot" | "gemini" | "ollama"
  provider = "auto",
  persist = true, -- remember last chosen agent / model / effort in stdpath("state")/pear/state.json
  state_path = nil, -- optional override path for state.json
  provider_order = { "claude", "codex", "agy", "opencode", "grok", "copilot", "gemini", "ollama" },
  providers = {
    claude = {
      cmd = "claude",
      model = nil, -- e.g. "sonnet", "haiku", "opus" (nil uses CLI default)
      effort = "low", -- "low" | "medium" | "high" | "xhigh" | "max" | nil
      extra_args = {},
      timeout_ms = 60000,
    },
    codex = {
      cmd = "codex",
      model = nil, -- e.g. "o3", "gpt-5-codex" (nil uses ~/.codex/config.toml)
      effort = "low", -- "low" | "medium" | "high" | "xhigh" | nil
      extra_args = {},
      timeout_ms = 60000,
    },
    agy = {
      cmd = "agy",
      model = nil, -- see `agy models` (nil uses agy default)
      effort = "low", -- "low" | "medium" | "high" | "xhigh" | "max" | nil
      extra_args = {},
      timeout_ms = 60000,
    },
    opencode = {
      cmd = "opencode",
      model = nil, -- e.g. "anthropic/claude-sonnet-4"
      effort = nil,
      extra_args = {},
      timeout_ms = 60000,
    },
    grok = {
      cmd = "grok",
      model = nil,
      effort = nil,
      extra_args = {},
      timeout_ms = 60000,
    },
    copilot = {
      cmd = "copilot",
      model = nil, -- "auto" or explicit model id
      effort = nil,
      extra_args = {},
      timeout_ms = 60000,
    },
    gemini = {
      cmd = "gemini",
      model = nil,
      effort = nil,
      extra_args = {},
      timeout_ms = 60000,
    },
    ollama = {
      endpoint = "http://127.0.0.1:11434/v1/chat/completions",
      model = "qwen2.5-coder:7b",
      effort = nil,
      api_key = nil,
      timeout_ms = 60000,
    },
  },
  context = {
    max_lines = 120,
    include_diagnostics = true,
    include_git_diff = true,
  },
  ui = {
    sidecar = {
      width = 0.72, -- fraction of columns (0..1) or integer columns > 1
      height = 0.74, -- fraction of lines (0..1) or integer lines > 1
      max_width = 96,
      max_height = 34,
      preview_enabled = false, -- Concept A: quiet single-pane by default (<C-o> toggles preview)
      preview_width = 0.40, -- fraction of float width when toggled on
      min_preview_cols = 100,
      border = "rounded",
      wrap = true,
      -- Blend with editor background like fff.nvim when supported by colorscheme.
      winhl = "Normal:Normal,FloatBorder:PearBorder,FloatTitle:PearTitleText,FloatFooter:PearSubtle",
    },
  },
  keymaps = {
    enabled = true,
    sidecar = "<leader>pt",
    ask = "<leader>pk",
    review = "<leader>pr",
    apply = "<leader>pa",
  },
}

---@type PearConfig
M.options = vim.deepcopy(M.defaults)

---@param opts? table
---@return PearConfig
function M.setup(opts)
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
  return M.options
end

return M
