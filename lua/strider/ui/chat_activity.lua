local folds = require("strider.ui.activity_folds")
local layout = require("strider.ui.activity_layout")
local output = require("strider.ui.tool_log")
local state = require("strider.state")
local follow = require("strider.ui.log_follow")

local changes = require("strider.ui.turn_changes")
local M = {}
local ns = vim.api.nvim_create_namespace("strider-chat-activity")
local style_ns = vim.api.nvim_create_namespace("strider-log")

local function activity(session)
	if not session.activity then session.activity = { blocks = {}, running = {} } end
	return session.activity
end

local function position(buf, id)
	if not id then return end
	local p = vim.api.nvim_buf_get_extmark_by_id(buf, ns, id, { details = true })
	if p[1] and not p[3].invalid then return p[1], p[3].end_row end
end

local function at(buf, row)
	local session = state.get_session("main")
	if not session or session.log_buf ~= buf or not session.activity then return end
	local marks = vim.api.nvim_buf_get_extmarks(buf, ns, { row, 0 }, { row, -1 }, { overlap = true, details = true })
	for _, mark in ipairs(marks) do
		if not mark[4].invalid and row <= mark[4].end_row then
			return session.activity.blocks[mark[1]], row - mark[2]
		end
	end
end

function M.configure(win)
	if not folds.configure(win) then return end
	local session = state.get_session("main")
	for id, block in pairs(activity(session).blocks) do
		local start = position(session.log_buf, id)
		if start then folds.apply(win, start, block) end
	end
end

local function install(session, block, start, choices)
	local buf = session.log_buf
	block.mark = vim.api.nvim_buf_set_extmark(buf, ns, start, 0, {
		id = block.mark, end_row = start + #block.rows - 1, end_col = #block.rows[#block.rows],
		right_gravity = true, end_right_gravity = false, invalidate = true, undo_restore = false,
	})
	activity(session).blocks[block.mark] = block
	layout.decorate(buf, style_ns, start, block)
	for _, win in ipairs(vim.fn.win_findbuf(buf)) do
		if vim.w[win].strider_fold_buf == buf then folds.apply(win, start, block, choices and choices[win]) end
	end
end

-- Keep the unchanged part of an open fold in place when an adjacent call
-- arrives. Appending at its end must not move a later call's anchor.
local function replace_rows(buf, start, old, rows)
	local first, suffix = 1, 0
	while first <= #old and first <= #rows and old[first] == rows[first] do first = first + 1 end
	while #old - suffix >= first and #rows - suffix >= first and old[#old-suffix] == rows[#rows-suffix] do
		suffix = suffix + 1
	end
	if first <= #old - suffix or first <= #rows - suffix then
		vim.api.nvim_buf_set_lines(buf, start + first - 1, start + #old - suffix, false,
			vim.list_slice(rows, first, #rows - suffix))
	end
end

local function render(session, block, insert_at, inspecting)
	local buf = session.log_buf
	local start = position(buf, block.mark)
	if block.mark and not start then return end
	start = start or insert_at or vim.api.nvim_buf_line_count(buf)
	local opened = folds.take(buf, block.mark and start, block)
	local old = block.rows or {}
	block.rows, block.fold = layout.rows(block)
	if #old > 0 then vim.api.nvim_buf_clear_namespace(buf, style_ns, start, start + #old) end
	replace_rows(buf, start, old, block.rows)
	install(session, block, start, opened)
	if not inspecting then M.trim(session) end
	follow.scroll_windows(buf)
end

local function starts_turn(role)
	return role == "user" or role == "steer" or role == "followup"
end

function M.boundary(session, role)
	if not session or not session.activity then return end
	session.activity.last = nil
	if starts_turn(role) then session.activity.changes = nil end
end

local function group(a, call, cwd)
	local last = a.last
	a.last = nil
	if (call.name == "edit" or call.name == "write") and type(call.args.path) == "string" and call.args.path ~= "" then
		local fresh = a.changes == nil
		a.changes = changes.add(a.changes, call, cwd)
		return a.changes, fresh
	end
	if last and last.explore and layout.explores(call.name) then
		table.insert(last.calls, call)
		a.last = last
		return last, false
	end
	local block = { role = "tools", explore = layout.explores(call.name), calls = { call } }
	a.last = block.explore and block or nil
	return block, true
end

local function add_thought(last, thought)
	if last and last.explore then
		local c = last.calls[#last.calls]
		c.thoughts = c.thoughts or {}
		table.insert(c.thoughts, thought)
		return last
	end
	return thought
end

-- Replay feeds the same tool and thought blocks into the same layout as RPC.
function M.group_history(blocks, cwd)
	local result, a = {}, {}
	for _, raw in ipairs(blocks) do
		local block, fresh = raw, true
		if raw.role == "tool_error" then
			a.last, fresh = nil, false
		elseif raw.role == "tool" then
			block, fresh = group(a, vim.tbl_extend("force", { args = {} }, raw.call), cwd)
		elseif raw.role == "thinking" then
			block = add_thought(a.last, { role = raw.role, text = raw.text })
			fresh = block ~= a.last
		else
			a.last = nil
			if starts_turn(raw.role) then a.changes = nil end
		end
		if fresh then table.insert(result, block) end
	end
	return result
end

function M.start(session, event)
	local a = activity(session)
	local args = {}
	for _, key in ipairs({ "path", "command", "pattern", "glob", "ignoreCase", "literal", "context", "limit", "offset", "intent", "task", "agent" }) do
		args[key] = (event.args or {})[key]
	end
	local call = { name = event.toolName, id = event.toolCallId, args = args, status = "running" }
	local block = group(a, call, session.cwd)
	if call.id then a.running[call.id] = { call = call, block = block } end
	render(session, block)
end

function M.thought(session, text, row, group_at_start)
	if not row then group_at_start = activity(session).last end
	local block = add_thought(group_at_start, { role = "thinking", text = text })
	render(session, block, row)
end

local function result_text(result)
	local parts = {}
	for _, part in ipairs(result and result.content or {}) do
		if part.type == "text" then table.insert(parts, part.text)
		elseif part.type == "image" then table.insert(parts, "[image]") end
	end
	return table.concat(parts, "\n")
end

function M.update(session, event, finished)
	local a = activity(session)
	local item = a.running[event.toolCallId]
	if not item then return end
	local c = item.call
	if not finished and c.name ~= "bash" then return end
	local result = (finished and event.result or event.partialResult) or {}
	local text = result_text(result)
	local details = type(result.details) == "table" and result.details or {}
	c.preview = output.preview(text, not finished)
	if finished then
		c.status = event.isError and "error" or "done"
		c.first_line = tonumber(details.firstChangedLine)
		c.exit = tonumber(details.exitCode) or tonumber(text:match("Command exited with code (%d+)%s*$"))
		if c.status == "error" then
			local diagnostic = vim.trim((text:gsub("Command exited with code %d+%s*$", "")))
			local line = diagnostic:match("[^\n]+$")
			c.diagnostic = line and vim.fn.strcharpart(line, 0, 512)
			a.last = nil
		end
		if type(details.diff) == "string" then
			c.added, c.removed = require("strider.rpc.tools").diff_stats(details.diff)
			c.truncated = vim.fn.strchars(details.diff) > 4096
			c.diff = c.truncated and vim.fn.strcharpart(details.diff, 0, 4096) .. "\n…" or details.diff
		end
		if #text <= 8192 and c.diff == details.diff then c.text = text end
		a.running[event.toolCallId] = nil
	end
	render(session, item.block)
end

function M.settled(session)
	if not session or not session.activity then return end
	for _, item in pairs(session.activity.running) do
		item.call.status = "interrupted"
		render(session, item.block)
	end
	session.activity.running, session.activity.last, session.activity.changes = {}, nil, nil
end

function M.restore(session, block, start, rows)
	block.rows = rows
	install(session, block, start)
end

function M.clear(session, cut)
	local a = activity(session)
	local buf = session.log_buf
	for id in pairs(a.blocks) do
		local start = position(buf, id)
		if not start or cut == -1 or start < cut then
			if start then folds.take(buf, start, a.blocks[id]) end
			if a.last == a.blocks[id] then a.last = nil end
			if a.changes == a.blocks[id] then a.changes = nil end
			for _, c in ipairs(a.blocks[id].calls or {}) do
				if c.id then a.running[c.id] = nil end
			end
			a.blocks[id] = nil
		end
	end
	vim.api.nvim_buf_clear_namespace(buf, ns, 0, cut)
	if cut == -1 then a.last, a.running = nil, {} end
end

function M.trim(session)
	local max = state.get_config().log_max_lines
	if not session or not session.log_buf or not vim.api.nvim_buf_is_valid(session.log_buf) then return end
	if not max or max <= 0 or session.history_start or session.live_block then return end
	local buf = session.log_buf
	local count = vim.api.nvim_buf_line_count(buf)
	if count <= max then return end
	local cut = count - max + math.floor(max * 0.2)
	local block, offset = at(buf, cut)
	if block and offset > 0 then
		local start = cut - offset
		local after = start + #block.rows
		-- Keep the newest activity inspectable, even if it alone exceeds the budget.
		cut = after < count and after or start
	end
	if cut > 0 then
		M.clear(session, cut)
		vim.api.nvim_buf_set_lines(buf, 0, cut, false, {})
	end
end

local links = require("strider.ui.chat_links")

function M.jump_at_cursor()
	local block, offset = at(vim.api.nvim_get_current_buf(), vim.fn.line(".") - 1)
	local target = block and block.targets and block.targets[offset]
	if block and block.explore then
		for _, c in ipairs(block.calls) do
			if c.name == "read" and offset == c.offset and c.args.path then
				local path = require("strider.rpc.tools").absolute_path(state.get_session("main"), c.args.path)
				target = { path = path, line = tonumber(c.args.offset) or 1 }
				break
			end
		end
	end
	links.jump(target or links.at_cursor())
end

function M.detail_at_cursor(raw)
	local block, offset = at(vim.api.nvim_get_current_buf(), vim.fn.line(".") - 1)
	if not block then
		if not raw and not links.jump(links.at_cursor(), true) then vim.cmd("normal! " .. vim.v.count1 .. "+") end
		return
	end
	local detail = require("strider.ui.transcript")
	if block.role == "thinking" then return detail.show_text("Thought", block.text) end
	for _, thought in ipairs(block.thought_ranges or {}) do
		if offset >= thought.first and offset <= thought.last then return detail.show_text("Thought", thought.text) end
	end
	local call = block.calls[1]
	for _, c in ipairs(block.calls) do
		if offset >= c.offset and offset <= c.last then call = c; break end
	end
	if block.changes then
		local target = block.targets[offset]
		if not raw and (offset == 0 or (target and target.file)) and vim.fn.foldclosed(".") >= 0 then
			vim.cmd("normal! zo")
			return
		end
		if target then
			call = target.call
			if not raw and target.detail then
				local session = state.get_session("main")
				return detail.request(call.ref, call.id, function(full)
					if full ~= "" and session.activity.blocks[block.mark] == block then
						call.diff, call.truncated = full, false
						render(session, block, nil, true)
					end
				end)
			end
			if not raw then return links.jump(target) end
		elseif not raw then
			if block.fold then vim.cmd("normal! zc") end
			return
		end
	elseif not raw and offset == 0 and #block.calls > 1 and vim.fn.foldclosed(".") >= 0 then
		vim.cmd("normal! zo")
		return
	end
	if call.text then return detail.show_text(layout.describe(call), call.text, call.diff) end
	if call.ref or call.status == "done" or call.status == "error" then return detail.request(call.ref, call.id) end
	vim.notify("This tool has no completed result yet", vim.log.levels.INFO)
end

return M
