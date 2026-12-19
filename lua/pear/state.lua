-- Persistent state for last selected provider / model / effort.
-- Stored under stdpath("state")/pear/state.json so it survives Neovim restarts.
local M = {}

local function default_path()
  return vim.fn.stdpath("state") .. "/pear/state.json"
end

---@param path? string
---@return table
function M.load(path)
  local p = path or default_path()
  if vim.fn.filereadable(p) ~= 1 then
    return {}
  end
  local ok, lines = pcall(vim.fn.readfile, p)
  if not ok or type(lines) ~= "table" then
    return {}
  end
  local dok, decoded = pcall(vim.json.decode, table.concat(lines, "\n"))
  if not dok or type(decoded) ~= "table" then
    return {}
  end
  return decoded
end

---@param data table
---@param path? string
---@return boolean
function M.save(data, path)
  local p = path or default_path()
  local dir = vim.fn.fnamemodify(p, ":h")
  if vim.fn.isdirectory(dir) == 0 then
    pcall(vim.fn.mkdir, dir, "p")
  end
  local ok, encoded = pcall(vim.json.encode, data)
  if not ok then
    return false
  end
  local wok = pcall(vim.fn.writefile, { encoded }, p)
  return wok
end

---Apply persisted provider/model/effort onto `opts` (in-place).
---@param opts table
---@param path? string
function M.apply(opts, path)
  local saved = M.load(path)
  if type(saved.provider) == "string" and saved.provider ~= "" then
    opts.provider = saved.provider
  end
  if type(saved.providers) == "table" then
    for name, pvals in pairs(saved.providers) do
      if type(pvals) == "table" then
        opts.providers[name] = opts.providers[name] or {}
        if type(pvals.model) == "string" and pvals.model ~= "" then
          opts.providers[name].model = pvals.model
        end
        if type(pvals.effort) == "string" and pvals.effort ~= "" then
          opts.providers[name].effort = pvals.effort
        end
      end
    end
  end
end

---Persist the selected provider name.
---@param provider_name string
---@param path? string
function M.save_provider(provider_name, path)
  local data = M.load(path)
  data.provider = provider_name
  return M.save(data, path)
end

---Persist model and/or effort for `provider_name` (passing `false` clears the key).
---@param provider_name string
---@param key "model"|"effort"
---@param value string|nil
---@param path? string
function M.save_provider_field(provider_name, key, value, path)
  local data = M.load(path)
  data.providers = type(data.providers) == "table" and data.providers or {}
  data.providers[provider_name] = type(data.providers[provider_name]) == "table"
      and data.providers[provider_name]
    or {}
  if value and value ~= "" then
    data.providers[provider_name][key] = value
  else
    data.providers[provider_name][key] = nil
  end
  return M.save(data, path)
end

return M
