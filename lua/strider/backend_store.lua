-- The provider owns the live thread. Codex excludes injected messages from
-- thread/turns/list, so retain that prefix for Strider's transcript and forks.
local root = vim.fs.joinpath(vim.fn.stdpath("state"), "strider")
local M = {}

local function path(kind, key)
	return vim.fs.joinpath(root, kind, vim.fn.sha256(key))
end

function M.read(kind, key)
	local file = io.open(path(kind, key), "rb")
	if not file then return nil end
	local data = file:read("*a")
	file:close()
	return vim.json.decode(data)
end

function M.write(kind, key, value)
	local target = path(kind, key)
	vim.fn.mkdir(vim.fs.dirname(target), "p", 448)
	local temp = target .. "." .. vim.fn.getpid()
	local ok, err = pcall(function()
		assert(vim.fn.writefile({ vim.json.encode(value) }, temp, "b") == 0, "Could not save Strider session state")
		assert(vim.uv.fs_rename(temp, target))
	end)
	if not ok then vim.uv.fs_unlink(temp); error(err) end
end

return M
