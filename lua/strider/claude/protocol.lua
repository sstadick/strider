local rex = require("strider.rex")
local M = {}

function M.uuid()
	local bytes = { string.byte(vim.uv.random(16), 1, 16) }
	bytes[7], bytes[9] = bytes[7] % 16 + 64, bytes[9] % 64 + 128
	local hex = vim.tbl_map(function(b) return string.format("%02x", b) end, bytes)
	return table.concat(hex, "", 1, 4)
		.. "-"
		.. table.concat(hex, "", 5, 6)
		.. "-"
		.. table.concat(hex, "", 7, 8)
		.. "-"
		.. table.concat(hex, "", 9, 10)
		.. "-"
		.. table.concat(hex, "", 11, 16)
end

function M.reply(c, id, response, err)
	if c.dead then return end
	c:write({
		type = "control_response",
		response = {
			request_id = id,
			subtype = err and "error" or "success",
			response = response,
			error = err,
		},
	})
	M.cancel(c, id)
end

function M.cancel(c, id)
	if c.permissions then c.permissions[id] = nil end
	rex.answered(c.lane, id)
end

function M.cancel_all(c)
	for id in pairs(c.permissions or {}) do
		M.cancel(c, id)
	end
end

local readable = {
	Read = true,
	Glob = true,
	Grep = true,
	WebSearch = true,
	WebFetch = true,
	LS = true,
	AskUserQuestion = true,
	StructuredOutput = true,
}

local function permitted(c, name) return c.busy and not c.aborted and (not c.read_only or readable[name] == true) end

local function ask(c, packet, index, answers, generation)
	local request = packet.request
	local q = (request.input.questions or {})[index]
	local function reply(result)
		if not c.permissions[packet.request_id] or c.generation ~= generation or c.aborted or not c.busy then return end
		M.reply(c, packet.request_id, result)
	end
	if not q then
		return reply({
			behavior = "allow",
			updatedInput = vim.tbl_extend("force", request.input, { answers = answers }),
		})
	end
	local function answer(value)
		if not c.permissions[packet.request_id] then return end
		if not value then return reply({ behavior = "deny", message = "Question cancelled" }) end
		answers[q.question] = value
		ask(c, packet, index + 1, answers, generation)
	end
	if q.multiSelect then
		local labels = vim.tbl_map(function(o) return o.label end, q.options or {})
		return vim.ui.input(
			{ prompt = q.question .. " (comma-separated: " .. table.concat(labels, ", ") .. ") " },
			answer
		)
	end
	local options = vim.deepcopy(q.options or {})
	table.insert(options, { label = "Write an answer", custom = true })
	vim.ui.select(options, { prompt = q.question, format_item = function(o) return o.label end }, function(o)
		if c.dead or c.generation ~= generation or c.aborted or not c.permissions[packet.request_id] then return end
		if o and o.custom then
			vim.ui.input({ prompt = q.question .. " " }, answer)
		else
			answer(o and o.label)
		end
	end)
end

function M.answer(c, packet)
	local request, id = packet.request or {}, packet.request_id
	if request.subtype == "hook_callback" and request.callback_id == "strider_permissions" then
		local name = (request.input or {}).tool_name
		local allowed = permitted(c, name)
		return M.reply(c, id, {
			hookSpecificOutput = {
				hookEventName = "PreToolUse",
				permissionDecision = allowed and (name == "AskUserQuestion" and "ask" or "allow") or "deny",
				permissionDecisionReason = allowed and "Allowed for this Strider turn"
					or "Strider read-only mode or inactive turn",
			},
		})
	elseif request.subtype ~= "can_use_tool" then
		return M.reply(c, id, nil, "Unsupported Claude control request: " .. tostring(request.subtype))
	end
	if not permitted(c, request.tool_name) then
		return M.reply(c, id, {
			behavior = "deny",
			message = "This tool is unavailable in Strider read-only mode or after the turn ended",
		})
	end
	if request.tool_name == "AskUserQuestion" then
		c.permissions = c.permissions or {}
		c.permissions[id] = true
		rex.waiting(c.lane, id, "question")
		return ask(c, packet, 1, {}, c.generation)
	end
	M.reply(c, id, { behavior = "allow", updatedInput = request.input or vim.empty_dict() })
end

return M
