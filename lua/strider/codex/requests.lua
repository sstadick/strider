local rex = require("strider.rex")
local M = {}

local function ask(questions, index, answers, reply)
	local q = questions[index]
	if not q then return reply({ answers = answers }) end
	local function next_question(value)
		if value then answers[q.id] = { answers = { value } } end
		ask(questions, index + 1, answers, reply)
	end
	if q.isSecret then return next_question(nil) end
	local function freeform() vim.ui.input({ prompt = q.question .. " " }, next_question) end
	local options = vim.deepcopy(q.options or {})
	if #options == 0 then return freeform() end
	if q.isOther then table.insert(options, { label = "Write an answer", custom = true }) end
	vim.ui.select(options, { prompt = q.question, format_item = function(o)
		return o.label .. (o.description and " · " .. o.description or "")
	end }, function(o)
		if o and o.custom then freeform() else next_question(o and o.label) end
	end)
end

function M.answer(client, packet)
	local method, p = packet.method, packet.params or {}
	local reply = function(result)
		client:write({ id = packet.id, result = result })
		rex.answered(client.lane, packet.id)
	end
	local active = client.turn ~= nil and p.threadId == client.thread and p.turnId == client.turn
	local writable = active and client.read_only == false
	if method == "item/commandExecution/requestApproval" or method == "item/fileChange/requestApproval" then
		reply({ decision = writable and "accept" or "decline" })
	elseif method == "item/permissions/requestApproval" then
		reply({ permissions = writable and p.permissions or vim.empty_dict(), scope = "turn" })
	elseif method == "item/tool/requestUserInput" then
		if not active then return reply({ answers = vim.empty_dict() }) end
		rex.waiting(client.lane, packet.id, "question")
		ask(p.questions, 1, vim.empty_dict(), reply)
	else
		-- Every server request needs a response, including capabilities this client lacks.
		client:write({ id = packet.id, error = { code = -32601, message = "Unsupported Strider request: " .. method } })
	end
end

return M
