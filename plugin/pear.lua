if vim.g.loaded_pear then
  return
end
vim.g.loaded_pear = true

vim.api.nvim_create_user_command("PearToggle", function()
  require("pear").toggle_sidecar()
end, { desc = "Toggle pear Sidecar split" })

vim.api.nvim_create_user_command("PearPeek", function()
  require("pear").peek()
end, { desc = "Peek current pear Ambient Whisper" })

vim.api.nvim_create_user_command("PearApply", function()
  require("pear").apply()
end, { desc = "Apply current pear suggestion" })

vim.api.nvim_create_user_command("PearDismiss", function()
  require("pear").dismiss()
end, { desc = "Dismiss current pear whisper" })

vim.api.nvim_create_user_command("PearReview", function()
  require("pear").review()
end, { desc = "Trigger an immediate pear review of the current buffer" })

vim.api.nvim_create_user_command("PearAsk", function(opts)
  require("pear").ask(opts.args)
end, { nargs = "*", desc = "Ask pear a question in the Sidecar split" })

vim.api.nvim_create_user_command("PearWatch", function()
  require("pear").set_mode("watching")
end, { desc = "Enable proactive Ambient Whisper watching" })

vim.api.nvim_create_user_command("PearQuiet", function()
  require("pear").set_mode("quiet")
end, { desc = "Pause proactive watching (on-demand only)" })

vim.api.nvim_create_user_command("PearProvider", function(opts)
  require("pear").set_provider(opts.args)
end, {
  nargs = "?",
  complete = function()
    return { "auto", "claude", "codex", "agy", "gemini", "ollama" }
  end,
  desc = "Switch active local AI provider (no args opens picker)",
})

vim.api.nvim_create_user_command("PearModel", function(opts)
  require("pear").set_model(opts.args)
end, {
  nargs = "?",
  complete = function()
    return { "default", "haiku", "sonnet", "opus" }
  end,
  desc = "Set model for active pear provider (no args opens live picker)",
})

vim.api.nvim_create_user_command("PearEffort", function(opts)
  require("pear").set_effort(opts.args)
end, {
  nargs = "?",
  complete = function()
    return { "default", "low", "medium", "high", "xhigh", "max" }
  end,
  desc = "Set reasoning effort for active pear provider (no args opens picker)",
})
