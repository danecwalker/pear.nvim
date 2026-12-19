if vim.g.loaded_pear then
  return
end
vim.g.loaded_pear = true

local function get_range(opts)
  return opts.range > 0 and { opts.line1, opts.line2 } or nil
end

vim.api.nvim_create_user_command("PearToggle", function(opts)
  require("pear").toggle_sidecar(get_range(opts))
end, { range = true, desc = "Toggle pear floating chat" })

vim.api.nvim_create_user_command("PearAsk", function(opts)
  require("pear").ask(opts.args, get_range(opts))
end, { nargs = "*", range = true, desc = "Ask pear a question in the floating chat" })

vim.api.nvim_create_user_command("PearReview", function(opts)
  require("pear").review(get_range(opts))
end, { range = true, desc = "Review current buffer or selection in pear chat" })

vim.api.nvim_create_user_command("PearApply", function()
  require("pear").apply()
end, { desc = "Apply latest suggested patch from pear chat" })

vim.api.nvim_create_user_command("PearRefresh", function()
  require("pear").refresh_providers()
end, { desc = "Re-scan local AI agents and endpoints" })

vim.api.nvim_create_user_command("PearProvider", function(opts)
  require("pear").set_provider(opts.args)
end, {
  nargs = "?",
  complete = function()
    local items = { "auto" }
    vim.list_extend(items, require("pear.providers").list_names())
    return items
  end,
  desc = "Switch active local AI provider (no args opens picker)",
})

vim.api.nvim_create_user_command("PearModel", function(opts)
  require("pear").set_model(opts.args)
end, {
  nargs = "?",
  complete = function()
    return { "default" }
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
