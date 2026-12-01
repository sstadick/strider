-- Content indices belong to a single assistant message. Finishing each part at
-- its stream position keeps commentary, thinking and parallel tool work ordered.
local M = {}
local strip_footer = require("strider.context").strip_strider_footer

local function finish(session, ui, text)
	local part = session.chat_part
	if not part then return end
	session.chat_part = nil
	text = text or part.text
	text = part.role == "assistant" and strip_footer(text) or vim.trim(text)
	ui.finalize_live_block(part.role, text, "main")
	session.chat_rendered = session.chat_rendered or {}
	session.chat_rendered[part.index] = text ~= "" and part.role or nil
end

function M.delta(session, delta, ui, message)
	local kind, phase = delta.type:match("^(text)_(%w+)$")
	if not kind then kind, phase = delta.type:match("^(thinking)_(%w+)$") end
	if not kind then return end
	local role = kind == "text" and "assistant" or "thinking"
	local index = delta.contentIndex or 0
	local content = message and message.content and message.content[index + 1]
	if kind == "thinking" and content and content.redacted then
		local active = session.chat_part
		if active and active.role == "thinking" and active.index == index then finish(session, ui, "") end
		return
	end
	local part = session.chat_part
	if not part or part.index ~= index or part.role ~= role then
		finish(session, ui)
		part = { role = role, index = index, text = "" }
		session.chat_part = part
		ui.start_live_block("main", role)
	end
	if phase == "delta" then
		part.text = part.text .. (delta.delta or "")
		ui.update_live_block(part.text, "main", role)
	elseif phase == "end" then
		finish(session, ui, delta.content)
	end
end

function M.complete(session, message, ui)
	local content = message.content or {}
	local active = session.chat_part
	if active then
		local part = content[active.index + 1]
		local final = part and (part.redacted and "" or part.type == "text" and part.text or part.thinking)
		finish(session, ui, final)
	end
	local rendered = session.chat_rendered or {}
	session.chat_rendered = nil
	for index, part in ipairs(content) do
		if rendered[index - 1] ~= (part.type == "text" and "assistant" or part.type) then
			if part.type == "text" and part.text and vim.trim(part.text) ~= "" then
				ui.append_block("assistant", strip_footer(part.text), "main")
			elseif part.type == "thinking" and not part.redacted and part.thinking and vim.trim(part.thinking) ~= "" then
				ui.append_block("thinking", vim.trim(part.thinking), "main")
			end
		end
	end
end

function M.settled(session, ui)
	finish(session, ui)
	session.chat_rendered = nil
end

return M
