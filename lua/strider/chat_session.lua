-- Keep only a backend-specific bookmark. The backend owns the conversation.
local M = {}
local pid = vim.fn.getpid()
local explicit_session = {
	["--no-session"] = true, ["--session"] = true, ["--session-id"] = true,
	["--continue"] = true, ["-c"] = true, ["--resume"] = true, ["-r"] = true, ["--fork"] = true,
}

local function bookmark_dir(cwd, cmd)
	local session_dir = vim.env.PI_CODING_AGENT_SESSION_DIR or ""
	for i, arg in ipairs(cmd) do
		local flag = arg:match("^[^=]+")
		if explicit_session[flag] then
			return nil
		end
		if flag == "--session-dir" then
			session_dir = arg:match("=(.*)$") or cmd[i + 1] or ""
		end
	end
	local key = { vim.uv.fs_realpath(cwd) or cwd, vim.env.PI_CODING_AGENT_DIR or "", session_dir }
	return vim.fs.joinpath(vim.fn.stdpath("state"), "strider", "chats", vim.fn.sha256(vim.json.encode(key)))
end

local function read_json_line(path)
	local ok, lines = pcall(vim.fn.readfile, path, "", 1)
	if ok and lines[1] then
		local valid, value = pcall(vim.json.decode, lines[1])
		if valid then
			return value
		end
	end
end

local function remembered_file(dir)
	local file = read_json_line(dir .. "/last")
	local stat = type(file) == "string" and vim.uv.fs_stat(file)
	if stat and stat.type == "file" then
		local header = read_json_line(file)
		if type(header) == "table" and header.type == "session" and type(header.id) == "string" then
			return file
		end
	end
end

local function claim(dir)
	-- Announce ourselves before checking contenders. Two simultaneous openers
	-- may both yield, but cannot both automatically write the same Pi tree.
	vim.fn.mkdir(dir, "p", 448)
	local mine = dir .. "/editor-" .. pid
	assert(vim.fn.writefile({}, mine) == 0, "could not create editor marker")
	for name in vim.fs.dir(dir) do
		local other = tonumber(name:match("^editor%-(%d+)$"))
		if other and other ~= pid then
			local alive, err = vim.uv.kill(other, 0)
			if alive or (err and not err:match("ESRCH")) then
				vim.uv.fs_unlink(mine)
				return false
			end
		end
	end
	return true
end

local function claim_bookmark(session, dir)
	if not dir then
		return
	end
	local ok, acquired = pcall(claim, dir)
	if not ok or not acquired then
		local reason = ok and "another editor has this project's chat open" or tostring(acquired)
		vim.notify("Strider started a separate chat: " .. reason, vim.log.levels.WARN)
		return
	end
	session.bookmark_dir = dir
	return dir
end

function M.backend_id(session, backend, home)
	local key = { vim.uv.fs_realpath(session.cwd) or session.cwd, home or "" }
	local dir = vim.fs.joinpath(vim.fn.stdpath("state"), "strider", backend, vim.fn.sha256(vim.json.encode(key)))
	if claim_bookmark(session, dir) then
		local id = read_json_line(dir .. "/last")
		if type(id) == "string" then return id end
	end
end

function M.prepare(session, cmd, fresh)
	local dir = claim_bookmark(session, bookmark_dir(session.cwd, cmd))
	if not dir or fresh then return end
	local file = remembered_file(dir)
	if file then
		vim.list_extend(cmd, { "--session", file })
	end
end

function M.remember(session, file)
	local dir = session.bookmark_dir
	if not dir or type(file) ~= "string" or file == "" then
		return
	end
	local tmp = dir .. "/last-" .. pid
	local ok, err = pcall(function()
		assert(vim.fn.writefile({ vim.json.encode(file) }, tmp) == 0)
		assert(vim.uv.fs_rename(tmp, dir .. "/last"))
	end)
	if not ok then
		vim.uv.fs_unlink(tmp)
		vim.notify("Could not remember Strider chat: " .. tostring(err), vim.log.levels.WARN)
	end
end

function M.release(session)
	if session and session.bookmark_dir then
		vim.uv.fs_unlink(session.bookmark_dir .. "/editor-" .. pid)
		session.bookmark_dir = nil
	end
end

return M
