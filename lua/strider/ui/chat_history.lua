local context = require("strider.context")
local log_pin = require("strider.log_pin")

local activity = require("strider.ui.chat_activity")
local activity_layout = require("strider.ui.activity_layout")

local M = {}

-- Format from the tail so a long history only pays the rendering cost of
-- the visible log. One edit keeps the positions of any newer, live prompts.
local function layout(blocks, limit, format, cwd)
	blocks = activity.group_history(blocks, cwd)
	local kept, total = {}, 0
	for index = #blocks, 1, -1 do
		local block = blocks[index]
		local text = block.text
		if block.role == "assistant" then
			text = context.strip_strider_footer(text)
		end
		local rich = block.role == "tools" or block.role == "thinking"
		local rows
		if rich then rows, block.fold = activity_layout.rows(block)
		else rows = format(block.role, text) end
		if limit > 0 and #rows > limit - total then
			if rich then
				rows, rich = { "  Earlier activity · :StriderTranscript" }, false
				block = { role = "notice", text = "" }
			else
				rows = vim.list_slice(rows, #rows - (limit - total) + 1)
			end
		end
		table.insert(kept, { role = block.role, text = text, rows = rows, activity = rich and block })
		total = total + #rows
		if limit > 0 and total >= limit then
			break
		end
	end
	local lines = {}
	for index = #kept, 1, -1 do
		kept[index].start = #lines
		vim.list_extend(lines, kept[index].rows)
	end
	return lines, kept
end

function M.replace(session, snapshot, buf, limit, format, decorate)
	local startup = snapshot.reason == "startup"
	local cut = startup and session.history_start or -1
	local live_pin = startup and session.last_user_message ~= session.history_pin and session.last_user_message
	session.history_start, session.history_pin = nil, nil
	local lines, spans = layout(snapshot.blocks, limit, format, session.cwd)
	activity.clear(session, cut)
	if not startup then session.detail_token, session.detail_callback = nil, nil end
	for _, name in ipairs({ "strider-log", "strider-log-pin-source" }) do
		vim.api.nvim_buf_clear_namespace(buf, vim.api.nvim_create_namespace(name), 0, cut)
	end
	session.last_user_message = live_pin or nil
	session.last_summary = nil
	if not startup or not live_pin then session.live_block = nil end
	session.tool_marks = {}
	vim.api.nvim_buf_set_lines(buf, 0, cut, false, lines)
	local pinned = live_pin
	for _, span in ipairs(spans) do
		if span.activity then activity.restore(session, span.activity, span.start, span.rows)
		else decorate(buf, span) end
		if not pinned and span.role == "user" then
			log_pin.record_user_message("main", span.text, buf, span.start, span.start + #span.rows - 1)
			pinned = true
		end
	end
	log_pin.refresh_for_buffer(buf)
end

return M
