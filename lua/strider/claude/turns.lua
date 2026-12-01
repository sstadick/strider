local lanes = require("strider.agent.lanes")
local history = require("strider.claude.history")
local protocol = require("strider.claude.protocol")
local M = {}

local function image(part)
	return { type = "image", source = { type = "base64", media_type = part.mimeType, data = part.data } }
end

local function inherited(c, content)
	if c.handoff_sent or not c.prefix or #c.prefix == 0 then return end
	table.insert(content, { type = "text", text = history.context_start })
	for _, row in ipairs(c.prefix) do
		table.insert(content, { type = "text", text = "Previous " .. row.role .. ":" })
		for _, part in ipairs(row.content) do
			table.insert(content, part.type == "image" and image(part) or part)
		end
	end
	table.insert(content, { type = "text", text = history.context_end })
end

function M.input(c, text, images)
	local content = {}
	inherited(c, content)
	local notes = require("strider.claude.notes").append(c, content)
	table.insert(
		content,
		{ type = "text", text = c.read_only and lanes.read_only_instruction or lanes.write_instruction }
	)
	table.insert(content, { type = "text", text = text })
	for _, part in ipairs(images or {}) do
		table.insert(content, image(part))
	end
	local sent = c:write({
		type = "user",
		uuid = protocol.uuid(),
		session_id = c.thread,
		message = { role = "user", content = content },
		parent_tool_use_id = vim.NIL,
	})
	if not sent then
		require("strider.claude.events").finish(c, { is_error = true, result = "Could not send the prompt to Claude" })
	else
		c.handoff_sent = true
		for _, id in ipairs(notes) do
			c.sent_notes[id] = true
		end
		if c.lane ~= "main" then table.insert(c.memory, { type = "user", message = { content = content } }) end
	end
	return sent
end

function M.start(c, name, text, images, done)
	if c.busy then return done("Claude is already running a turn") end
	if c.stop_requested then
		c.stop_requested = nil
		require("strider.rpc.messages").handle_agent_settled({ aborted = true }, c.lane)
		return done()
	end
	c.plan = name == "plan" and c.lane == "review"
	if name == "plan" and not c.plan then return done("Use :StriderReview to start a walkthrough") end
	if c.plan ~= (c.schema == true) then
		return require("strider.claude.sessions").reconfigure(c, function(err)
			if err then
				done(err)
			else
				M.start(c, name, text, images, done)
			end
		end, c.plan)
	end
	c.read_only = lanes.read_only(c.session, name)
	c.busy, c.aborted, c.api_error, c.last_text, c.result = true, false, nil, nil, nil
	c.tools, c.tasks, c.queue, c.generation = {}, {}, {}, c.generation + 1
	if lanes.instructions[name] then text = lanes.instructions[name] .. "\n\n" .. text end
	c:request({ subtype = "set_permission_mode", mode = c.read_only and "plan" or "acceptEdits" }, function(_, err)
		if err then
			c.busy = false
			return done(err)
		end
		if c.aborted then
			require("strider.claude.events").finish(c, { subtype = "success" })
			return done()
		end
		if M.input(c, text, images) then done() end
	end)
end

return M
