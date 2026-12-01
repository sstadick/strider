local M = {}
local ns = vim.api.nvim_create_namespace("strider-chat-return")

local function under_cursor(line, col, pattern)
	local from = 1
	while from <= #line do
		local first, last = line:find(pattern, from)
		if not first or first > col then return end
		if col <= last then return line:sub(first, last) end
		from = last + 1
	end
end

local function destination(line, col)
	local link = under_cursor(line, col, "%b[]%s*%b()")
	if link then
		local dest = vim.trim(link:match("^%b[]%s*(%b())$"):sub(2, -2))
		return dest:match("^<(.-)>") or (dest:gsub("%s+[\"'].-[\"']$", ""))
	end
	local quoted = under_cursor(line, col, "`[^`]+`") or under_cursor(line, col, "<[^<>]+>")
	if quoted then return quoted:sub(2, -2) end
	local word = under_cursor(line, col, "[^%s`<>\"'|%[%]]+")
	if word then return (word:gsub("^[(]+", ""):gsub("[,;:.!?)]+$", "")) end
end

function M.reference(line, col, cwd)
	local raw = destination(line, col)
	if not raw or raw == "" then return end
	if raw:match("^https?://") then return { url = raw } end
	if raw:match("^%a[%w+.-]*://") and not vim.startswith(raw, "file://") then return end
	local path, row, column = raw:match("^(.-):(%d+):(%d+)$")
	if not path then path, row = raw:match("^(.-):(%d+)$") end
	if not path then path, row = raw:match("^(.-):(%d+)%-%d+$") end
	if not path then path, row = raw:match("^(.-):(%d+):.+$") end
	if not path then path, row = raw:match("^(.-)#L(%d+)%-L%d+$") end
	if not path then path, row = raw:match("^(.-)#L(%d+)$") end
	path = path or raw
	if vim.startswith(path, "file://") then path = vim.uri_to_fname(path)
	else path = vim.uri_decode(path) end
	if path == "" or path:find("[%z\r\n]") then return end
	if path:sub(1, 1) ~= "/" and path:sub(1, 2) ~= "~/" then path = vim.fs.joinpath(cwd, path) end
	return { path = vim.fs.normalize(path, { expand_env = false }), line = tonumber(row) or 1, col = tonumber(column) }
end

local function forget(origin)
	if origin and vim.api.nvim_buf_is_valid(origin.buf) then
		vim.api.nvim_buf_del_extmark(origin.buf, ns, origin.mark)
	end
end

function M.jump(target, quiet)
	if not target then return false end
	if target.url then
		vim.notify("Press gx to open this web link", vim.log.levels.INFO)
		return true
	end
	local buf, win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
	local view = vim.fn.winsaveview()
	local opened = require("strider.ui").jump_to_file(target.path, target.line, { explicit = true, col = target.col, quiet = quiet })
	if not opened then
		if vim.api.nvim_win_is_valid(win) then vim.api.nvim_set_current_win(win) end
		return false
	end
	forget(vim.t.strider_chat_return)
	local mark = vim.api.nvim_buf_set_extmark(buf, ns, view.lnum - 1, view.col, {})
	vim.t.strider_chat_return = { buf = buf, win = win, mark = mark, view = view }
	return true
end

function M.back()
	local origin = vim.t.strider_chat_return
	local session = require("strider.state").get_session("main")
	if not origin or not session or session.log_buf ~= origin.buf or not vim.api.nvim_buf_is_valid(origin.buf) then
		vim.notify("No chat jump to return to", vim.log.levels.INFO)
		return
	end
	local win = origin.win
	if not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_buf(win) ~= origin.buf then
		win = require("strider.ui").open_log({}, "main")
	end
	vim.api.nvim_set_current_win(win)
	local pos = vim.api.nvim_buf_get_extmark_by_id(origin.buf, ns, origin.mark, {})
	local view = origin.view
	if pos[1] then
		view.topline = math.max(1, view.topline + pos[1] + 1 - view.lnum)
		view.lnum, view.col = pos[1] + 1, pos[2]
	end
	vim.fn.winrestview(view)
	forget(origin)
	vim.t.strider_chat_return = nil
end

function M.at_cursor()
	local pos = vim.api.nvim_win_get_cursor(0)
	local session = require("strider.state").get_session("main")
	return M.reference(vim.api.nvim_get_current_line(), pos[2] + 1, session.cwd)
end

function M.open_web()
	local target = M.at_cursor()
	if target and target.url then
		local _, err = vim.ui.open(target.url)
		if err then vim.notify(tostring(err), vim.log.levels.WARN) end
	end
end

return M
