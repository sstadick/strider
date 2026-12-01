local state = require("strider.state")

local M = {}

local anchors = vim.api.nvim_create_namespace("strider-stream-position")
local function start_row(lb)
	local pos = vim.api.nvim_buf_get_extmark_by_id(lb.buf, anchors, lb.anchor, {})
	return pos[1] or vim.api.nvim_buf_line_count(lb.buf)
end

local THROTTLE_MS = 50

local function normalize_lane(lane)
	return state.normalize_lane(lane)
end

local function create(lane, ensure_log_buffer)
	local buf = ensure_log_buffer(lane)
	return {
		buf = buf,
		anchor = vim.api.nvim_buf_set_extmark(buf, anchors, vim.api.nvim_buf_line_count(buf), 0, { right_gravity = false }),
		pending_text = nil,
		flush_pending = false,
	}
end

function M.start(lane, deps, kind)
	lane = normalize_lane(lane)
	local session = state.get_session(lane)
	if not session then
		return
	end
	if session.live_block then
		deps.finalize(nil, nil, lane)
	end
	session.live_block = create(lane, deps.ensure_log_buffer)
	if lane == "main" and kind == "thinking" and session.activity then
		session.live_block.thought_group = session.activity.last
	end
end

function M.ensure(lane, deps)
	lane = normalize_lane(lane)
	local session = state.get_session(lane)
	if not session or session.live_block then
		return
	end
	session.live_block = create(lane, deps.ensure_log_buffer)
end

local function flush(lb, scroll, final)
	local text = lb.pending_text
	lb.pending_text, lb.flush_pending = nil, false
	if not text or not vim.api.nvim_buf_is_valid(lb.buf) then return end
	local lines = vim.split(text, "\n", { plain = true })
	while #lines > 1 and lines[#lines] == "" do table.remove(lines) end
	if final then lines[#lines + 1] = "" end
	local start = start_row(lb)
	local old = lb.rows or {}
	local first = 1
	while first <= #old and first <= #lines and old[first] == lines[first] do first = first + 1 end
	if first <= #old or first <= #lines then
		vim.api.nvim_buf_set_lines(lb.buf, start + first - 1, start + #old, false, vim.list_slice(lines, first))
	end
	lb.anchor = vim.api.nvim_buf_set_extmark(lb.buf, anchors, start, 0, { id = lb.anchor, right_gravity = true })
	if lb.mark then lb.mark_id = lb.mark(lb.buf, start, lb.mark_id) end
	lb.rows = lines
	scroll(lb.buf)
end

function M.update(full_text, lane, deps)
	lane = normalize_lane(lane)
	local session = state.get_session(lane)
	local lb = session and session.live_block
	if not lb or not vim.api.nvim_buf_is_valid(lb.buf) then
		return
	end
	lb.mark = deps.mark
	lb.pending_text = full_text
	if lb.flush_pending then
		return
	end
	lb.flush_pending = true
	vim.defer_fn(function()
		local current = state.get_session(lane)
		if current and current.live_block == lb then
			flush(lb, deps.scroll)
		end
	end, THROTTLE_MS)
end

function M.finalize(label, text, lane, deps)
	lane = normalize_lane(lane)
	local session = state.get_session(lane)
	if not session then
		return
	end
	local lb = session.live_block
	session.live_block = nil
	if lb and vim.api.nvim_buf_is_valid(lb.buf) then
		if lane == "main" and label == "assistant" and text and vim.trim(text) ~= "" then
			lb.mark, lb.pending_text = deps.mark, text
			flush(lb, deps.scroll, true)
			vim.api.nvim_buf_del_extmark(lb.buf, anchors, lb.anchor)
			return
		end
		local row = start_row(lb)
		vim.api.nvim_buf_del_extmark(lb.buf, anchors, lb.anchor)
		if lb.mark_id then vim.api.nvim_buf_del_extmark(lb.buf, vim.api.nvim_create_namespace("strider-log"), lb.mark_id) end
		if lb.rows then vim.api.nvim_buf_set_lines(lb.buf, row, row + #lb.rows, false, {}) end
		if lane == "main" and label == "thinking" and text and vim.trim(text) ~= "" then
			deps.thought(session, text, row, lb.thought_group)
			return
		end
	end
	if label and text and vim.trim(text) ~= "" then
		deps.append_block(label, text, lane)
	end
end

return M
