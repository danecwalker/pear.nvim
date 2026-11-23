local M = {}

---@class PearConfig
M.defaults = {
  -- "auto" picks the first available CLI in `provider_order`, or set explicitly:
  -- "claude" | "codex" | "agy" | "gemini" | "ollama"
  provider = "auto",
  provider_order = { "claude", "codex", "agy", "gemini", "ollama" },
  providers = {
    claude = {
      cmd = "claude",
      model = nil, -- e.g. "sonnet", "haiku", "opus" (nil uses CLI default)
      effort = "low", -- "low" | "medium" | "high" | "xhigh" | "max" | nil
      extra_args = {},
      timeout_ms = 45000,
    },
    codex = {
      cmd = "codex",
      model = nil, -- e.g. "o3", "gpt-5-codex" (nil uses ~/.codex/config.toml)
      effort = "low", -- "low" | "medium" | "high" | "xhigh" | nil
      extra_args = {},
      timeout_ms = 45000,
    },
    agy = {
      cmd = "agy",
      model = nil, -- see `agy models` (nil uses agy default)
      effort = "low", -- "low" | "medium" | "high" | "xhigh" | "max" | nil
      extra_args = {},
      timeout_ms = 45000,
    },
    gemini = {
      cmd = "gemini",
      model = nil,
      effort = nil,
      extra_args = {},
      timeout_ms = 45000,
    },
    ollama = {
      endpoint = "http://127.0.0.1:11434/v1/chat/completions",
      model = "qwen2.5-coder:7b",
      effort = nil,
      api_key = nil,
      timeout_ms = 45000,
    },
  },
  mode = "watching", -- "watching" | "quiet"
  trigger = {
    events = { "InsertLeave", "CursorHold", "BufWritePost" },
    debounce_ms = 1200,
    min_lines = 3,
    max_context_lines = 120,
    include_diagnostics = true,
    include_git_diff = true,
    ignore_filetypes = {
      "help",
      "qf",
      "lazy",
      "mason",
      "TelescopePrompt",
      "oil",
      "netrw",
      "neo-tree",
      "NvimTree",
      "gitcommit",
      "pear_sidecar",
    },
  },
  ui = {
    whisper = {
      enabled = true,
      sign = "🍐",
      sign_priority = 20,
      max_summary_len = 72,
      border = "rounded",
      max_float_width = 76,
    },
    sidecar = {
      width = 0.35, -- fraction of columns (0..1) or integer columns > 1
      position = "right", -- "right" | "left"
      wrap = true,
    },
  },
  keymaps = {
    enabled = true,
    peek = "<leader>pp",
    apply = "<leader>pa",
    dismiss = "<leader>px",
    sidecar = "<leader>pt",
    review = "<leader>pr",
    ask = "<leader>pk",
    toggle_mode = "<leader>pm",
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
