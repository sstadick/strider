local messages = require("strider.rpc.messages")
local tool_events = require("strider.rpc.tool_events")
local state = require("strider.state")
local ui = require("strider.ui")
local history = require("strider.codex.history")
local review = require("strider.agent.review")
local lanes = require("strider.agent.lanes")
local M = {}

M.operations = lanes.operations

function M.input(text, images)
	local input = { { type = "text", text = text } }
	for _, img in ipairs(images or {}) do
		if img.path then table.insert(input, { type = "localImage", path = img.path })
		else table.insert(input, { type = "image", url = "data:" .. img.mimeType .. ";base64," .. img.data }) end
	end
	for line in text:gmatch("[^\n]+") do
		local path = line:match("^@image (/.+)$")
		if path then table.insert(input, { type = "localImage", path = path }) end
	end
	return input
end

local function active(c, id)
	if not c.starting then return end
	c.turn, c.starting = id, false
	if c.stop_requested then c.stop_requested = nil; c:interrupt() end
end

function M.start(c, name, text, images, done)
	if c.stop_requested then
		c.stop_requested = nil
		M.finish(c, { status = "interrupted" })
		return done()
	end
	local pending = state.peek_pending_request(c.lane)
	c.plan = name == "plan" and c.lane == "review"
	if name == "plan" and not c.plan then return done("Use :StriderReview to start a walkthrough") end
	c.read_only = lanes.read_only(c.session, name)
	if lanes.instructions[name] then text = lanes.instructions[name] .. "\n\n" .. text end
	local input = M.input(text, images)
	table.insert(input, 1, { type = "text", text = c.read_only and lanes.read_only_instruction or lanes.write_instruction })
	local params = { threadId = c.thread, input = input, model = c.model, effort = c.effort,
		sandboxPolicy = { type = c.read_only and "readOnly" or "dangerFullAccess" },
		approvalPolicy = "never", outputSchema = c.plan and review.schema or nil }
	c.starting, c.tools = true, {}
	c:request("turn/start", params, function(result, err)
		if pending ~= state.peek_pending_request(c.lane) then return end
		if result then active(c, result.turn.id) end
		done(err)
	end)
end

local function message(c, content, reason, err)
	messages.handle_message_end({ message = { role = "assistant", content = content,
		stopReason = reason or "stop", errorMessage = err } }, c.lane)
end

function M.finish(c, turn)
	local err = turn.error and turn.error.message
	if turn.status == "failed" then err = err or "Codex turn failed" end
	if turn.status == "completed" and c.plan then
		local ok, accepted = pcall(review.ingest, c.plan_text)
		if not ok or not accepted then err = "Could not open the Codex review plan: " .. tostring(accepted or "no valid stops") end
	end
	if c.compact_done then
		local done = c.compact_done
		c.compact_done = nil
		done(err or (turn.status == "interrupted" and "Compaction interrupted" or nil))
	end
	if err then message(c, {}, "error", err) end
	messages.handle_agent_settled({ aborted = turn.status == "interrupted" }, c.lane)
	c.turn, c.starting, c.plan, c.plan_text, c.stop_requested = nil, nil, nil, nil, nil
	c.tools, c.summary_item, c.summary_index = {}, nil, nil
end

local function stream(c, kind, fields)
	fields.type = kind
	messages.handle_message_update({ assistantMessageEvent = fields }, c.lane)
end

local function summary_delta(c, p)
	if p.delta == "" then return end
	local next_part = c.summary_item == p.itemId and c.summary_index ~= p.summaryIndex
	c.summary_item, c.summary_index = p.itemId, p.summaryIndex
	stream(c, "thinking_delta", { delta = (next_part and "\n" or "") .. p.delta })
end

local function tool(c, call, finished)
	if not c.tools[call.id] then
		tool_events.handle_tool_start({ toolName = call.name, toolCallId = call.id, args = call.args }, c.lane)
		c.tools[call.id] = call
	end
	if finished then
		if call.status == "error" and c.lane ~= "main" and call.name == "edit" then
			ui.append_block("error", "Edit failed: " .. call.args.path, c.lane)
			c.session.tool_paths[call.id] = nil
			ui.pop_tool_insert_row(call.id, c.lane)
			c.tools[call.id] = nil
			return
		end
		tool_events.handle_tool_end({ toolName = call.name, toolCallId = call.id, isError = call.status == "error",
			result = { content = { { type = "text", text = call.text } }, details = { diff = call.diff, exitCode = call.exit } },
		}, c.lane)
		c.tools[call.id] = nil
	end
end

local function item_event(c, item, finished)
	if item.type == "agentMessage" and finished then
		if c.plan then c.plan_text = item.text
		else message(c, { { type = "text", text = item.text } }) end
	elseif item.type == "reasoning" and finished then
		local text = table.concat(item.summary or {}, "\n")
		if c.summary_item == item.id then
			stream(c, "thinking_end", { content = text ~= "" and text or nil })
			c.summary_item, c.summary_index = nil, nil
		elseif text ~= "" then
			ui.append_block("thinking", text, c.lane)
		end
	else
		for _, call in ipairs(history.tools(item)) do tool(c, call, finished) end
	end
end

function M.event(c, method, p)
	if method == "turn/started" then return active(c, p.turn.id) end
	if not c.turn or (p.turnId and c.turn ~= p.turnId) then return end
	if method == "turn/completed" and p.turn.id == c.turn then return M.finish(c, p.turn) end
	if method == "item/started" or method == "item/completed" then
		return item_event(c, p.item, method == "item/completed")
	end
	if method == "item/commandExecution/outputDelta" and c.lane == "main" then
		local call = c.tools[p.itemId]
		if call then
			local text = call.text .. p.delta
			local length = vim.fn.strchars(text)
			call.text = length > 8192 and vim.fn.strcharpart(text, length - 8192) or text
			ui.update_chat_tool({ toolCallId = p.itemId, partialResult = { content = { { type = "text", text = call.text } } } }, false)
		end
	elseif method == "item/reasoning/summaryTextDelta" and c.lane == "main" then
		summary_delta(c, p)
	elseif method == "item/agentMessage/delta" and not c.plan then
		stream(c, "text_delta", { delta = p.delta })
	end
end

return M
