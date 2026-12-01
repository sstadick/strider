-- Pi uses the original RPC protocol. Other drivers translate their wire protocol
-- at the job boundary and deliver results to the same lane/UI handlers.
local drivers = { codex = "strider.codex", claude = "strider.claude" }
local M = {}

function M.names()
	local names = vim.tbl_keys(drivers)
	table.sort(names)
	table.insert(names, 1, "pi")
	return names
end

function M.label(name)
	return name:sub(1, 1):upper() .. name:sub(2)
end

local function key(cwd)
	return vim.uv.fs_realpath(cwd) or cwd
end

local choices = {}

function M.current(cwd)
	cwd = key(cwd or vim.fn.getcwd())
	if choices[cwd] == nil then
		local ok, saved = pcall(require("strider.backend_store").read, "backend", cwd)
		if not ok then vim.notify("Could not read this project's saved Strider backend", vim.log.levels.WARN) end
		choices[cwd] = ok and M.supports(saved) and saved or false
	end
	return choices[cwd] or require("strider.state").get_config().backend
end

function M.remember(cwd, name)
	cwd = key(cwd)
	require("strider.backend_store").write("backend", cwd, name)
	choices[cwd] = name
end

function M.supports(name)
	return name == "pi" or drivers[name] ~= nil
end

function M.driver(name)
	return drivers[name] and require(drivers[name])
end

return M
