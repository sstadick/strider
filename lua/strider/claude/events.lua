local messages = require("strider.rpc.messages")
local tools = require("strider.rpc.tool_events")
local history = require("strider.claude.history")
local review = require("strider.agent.review")
local M = {}

local function message(c, content, err)
	messages.handle_message_end({ message = { role = "assistant", content = content,
		stopReason = err and "error" or "stop", errorMessage = err } }, c.lane)
end

function M.partial(c, event)
	if c.plan or event.type ~= "content_block_delta" then return end
	local d = event.delta or {}
	if d.type == "text_delta" or d.type == "thinking_delta" then
		messages.handle_message_update({ assistantMessageEvent = {
			type = d.type, delta = d.text or d.thinking or "", contentIndex = event.index,
		} }, c.lane)
	end
end

function M.assistant(c, packet)
	local content = packet.message.content or {}
	if packet.isApiErrorMessage or packet.error then c.api_error = history.text(content) end
	c.last_text = history.text(content)
	if not c.plan and not c.api_error then message(c, content) end
	for _, part in ipairs(content) do
		if part.type == "tool_use" and part.name ~= "StructuredOutput" then
			local call = history.call(part)
			c.tools[part.id] = call
			tools.handle_tool_start({ toolName = call.name, toolCallId = call.id, args = call.args }, c.lane)
		end
	end
end

function M.user(c, packet)
	local content = packet.message and packet.message.content
	if type(content) ~= "table" then return end
	for _, p in ipairs(content) do
		local call = p.type == "tool_result" and c.tools[p.tool_use_id]
		if call then
			local text = history.text(p.content)
			tools.handle_tool_end({ toolName = call.name, toolCallId = call.id, isError = p.is_error,
				result = { content = { { type = "text", text = text } } } }, c.lane)
			c.tools[call.id] = nil
		end
	end
end

function M.finish(c, packet)
	local err = c.api_error
	if packet.is_error or packet.subtype ~= "success" then
		err = err or packet.result or table.concat(packet.errors or { packet.subtype }, "\n")
	end
	if c.plan and not err and not c.aborted then
		local plan = packet.structured_output and vim.json.encode(packet.structured_output) or packet.result or c.last_text
		local ok, accepted = pcall(review.ingest, plan)
		if not ok or not accepted then err = "Claude returned an invalid review plan" end
	elseif not c.last_text and not err and packet.result and not c.aborted then
		message(c, { { type = "text", text = packet.result } })
	end
	if err and not c.aborted then message(c, {}, err) end
	if not err and not c.aborted and #c.queue > 0 then
		return c:next_input()
	end
	c.busy, c.queue = false, {}
	messages.handle_agent_settled({ aborted = c.aborted }, c.lane)
end

return M
