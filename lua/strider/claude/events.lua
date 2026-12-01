local messages = require("strider.rpc.messages")
local tools = require("strider.rpc.tool_events")
local history = require("strider.claude.history")
local review = require("strider.agent.review")
local M = {}

local function message(c, content, err)
	messages.handle_message_end({
		message = {
			role = "assistant",
			content = content,
			stopReason = err and "error" or "stop",
			errorMessage = err,
		},
	}, c.lane)
end

function M.partial(c, event)
	if c.plan or event.type ~= "content_block_delta" then return end
	local d = event.delta or {}
	if d.type == "text_delta" or d.type == "thinking_delta" then
		messages.handle_message_update({
			assistantMessageEvent = {
				type = d.type,
				delta = d.text or d.thinking or "",
				contentIndex = event.index,
			},
		}, c.lane)
	end
end

function M.assistant(c, packet)
	local content = (packet.message or {}).content or {}
	if c.lane ~= "main" then table.insert(c.memory, { type = "assistant", message = { content = content } }) end
	if packet.isApiErrorMessage or packet.error then c.api_error = history.text(content) end
	c.last_text = history.text(content)
	if not c.plan and not c.api_error then message(c, content) end
	for _, part in ipairs(content) do
		if part.type == "tool_use" and part.name ~= "StructuredOutput" and not c.tools[part.id] then
			local call = history.call(part)
			c.tools[part.id] = call
			tools.handle_tool_start({ toolName = call.name, toolCallId = call.id, args = call.args }, c.lane)
		end
	end
end

function M.user(c, packet)
	local content = packet.message and packet.message.content
	if type(content) ~= "table" then return end
	if c.lane ~= "main" then table.insert(c.memory, { type = "user", message = { content = content } }) end
	for _, p in ipairs(content) do
		local call = p.type == "tool_result" and c.tools[p.tool_use_id]
		if call then
			local text = history.text(p.content)
			if p.is_error then c.session.tool_paths[call.id] = nil end
			tools.handle_tool_end({
				toolName = call.name,
				toolCallId = call.id,
				isError = p.is_error,
				result = { content = { { type = "text", text = text } } },
			}, c.lane)
			c.tools[call.id] = nil
		end
	end
end

function M.finish(c, packet)
	if not c.busy then return end
	local err = c.api_error ~= "" and c.api_error or nil
	if packet.is_error or packet.subtype ~= "success" then
		local result = packet.result ~= "" and packet.result or nil
		local errors = table.concat(packet.errors or {}, "\n")
		err = err or result or (errors ~= "" and errors) or packet.subtype or "Claude turn failed"
	end
	if c.plan and not err and not c.aborted then
		local plan = packet.structured_output and vim.json.encode(packet.structured_output)
			or packet.result
			or c.last_text
		local ok, accepted = pcall(review.ingest, plan)
		if not ok or not accepted then err = "Claude returned an invalid review plan" end
	elseif
		(not c.last_text or c.last_text == "")
		and not err
		and packet.result
		and not c.aborted
		and not c.compact_done
	then
		message(c, { { type = "text", text = packet.result } })
	end
	if err and not c.aborted then message(c, {}, err) end
	if not err and not c.aborted and #c.queue > 0 then
		c.api_error, c.last_text, c.result = nil, nil, nil
		return c:next_input()
	end
	c.busy, c.queue, c.result = false, {}, nil
	require("strider.claude.protocol").cancel_all(c)
	if c.compact_done then
		local done = c.compact_done
		c.compact_done = nil
		done(c.aborted and "Compaction interrupted" or err)
	end
	messages.handle_agent_settled({ aborted = c.aborted }, c.lane)
end

function M.receive(c, packet)
	if packet.session_id and packet.session_id ~= c.thread then return end
	if packet.type == "system" and packet.subtype == "init" then
		c.model = packet.model or c.model
		require("strider.claude.sessions").widget(c)
	end
	if not c.busy then return end
	if packet.type == "stream_event" then
		M.partial(c, packet.event or {})
	elseif packet.type == "assistant" then
		M.assistant(c, packet)
	elseif packet.type == "user" then
		M.user(c, packet)
	elseif packet.type == "result" then
		if next(c.tasks) and not c.aborted and not packet.is_error then
			c.result = packet
		else
			M.finish(c, packet)
		end
	elseif packet.type == "system" and packet.task_id then
		if packet.subtype == "task_started" then
			c.tasks[packet.task_id] = true
		elseif packet.subtype == "task_notification" then
			c.tasks[packet.task_id] = nil
			if not next(c.tasks) and c.result then M.finish(c, c.result) end
		end
	end
end

return M
