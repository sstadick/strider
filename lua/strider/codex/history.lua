local lanes = require("strider.agent.lanes")
local M = {}

local function user_text(input)
	local parts = {}
	for index, part in ipairs(input or {}) do
		if part.type == "text" then
			local mode = index == 1 and #input > 1
				and (part.text == lanes.read_only_instruction or part.text == lanes.write_instruction)
			if not mode then table.insert(parts, part.text) end
		elseif part.type == "image" or part.type == "localImage" then table.insert(parts, "[image]") end
	end
	return table.concat(parts, "\n")
end

function M.tools(item)
	local calls = {}
	if item.type == "commandExecution" then
		calls[1] = { id = item.id, name = "bash", args = { command = item.command },
			text = item.aggregatedOutput or "", exit = item.exitCode }
	elseif item.type == "fileChange" then
		for i, change in ipairs(item.changes or {}) do
			calls[i] = { id = item.id .. "/" .. i, name = "edit", args = { path = change.path },
				diff = change.diff, text = change.diff or "" }
		end
	elseif item.type == "mcpToolCall" then
		calls[1] = { id = item.id, name = item.server .. "/" .. item.tool, args = {},
			text = item.error and item.error.message or (item.result and vim.json.encode(item.result)) or "" }
	end
	for _, call in ipairs(calls) do
		call.status = (item.status == "failed" or item.status == "declined" or (call.exit and call.exit ~= 0))
			and "error" or "done"
		call.preview = require("strider.ui.tool_log").preview(call.text, false)
	end
	return calls
end

function M.blocks(turns)
	local blocks = {}
	for _, turn in ipairs(turns) do
		for _, item in ipairs(turn.items or {}) do
			local role, text
			if item.type == "userMessage" then role, text = "user", user_text(item.content)
			elseif item.type == "agentMessage" then role, text = "assistant", item.text
			elseif item.type == "reasoning" then role, text = "thinking", table.concat(item.summary or {}, "\n") end
			if text and text ~= "" then table.insert(blocks, { role = role, text = text }) end
			for _, call in ipairs(M.tools(item)) do table.insert(blocks, { role = "tool", call = call }) end
		end
	end
	return blocks
end

-- Paginated threads return empty turns on resume. Legacy threads carry their history inline.
function M.pages(client, method, params, cb)
	local rows = {}
	local function next_page(result, err)
		if err then return cb(nil, err) end
		vim.list_extend(rows, result.data)
		if not result.nextCursor then return cb(rows) end
		params.cursor = result.nextCursor
		client:request(method, params, next_page)
	end
	client:request(method, params, next_page)
end

function M.turns(client, thread, cb)
	if thread.historyMode ~= "paginated" then return cb(thread.turns or {}) end
	M.pages(client, "thread/turns/list", { threadId = thread.id, itemsView = "full", sortDirection = "asc" },
		function(turns, err)
			if err and err:find("before first user message", 1, true) then return cb({}) end
			cb(turns, err)
		end)
end

function M.load(client, thread, cb)
	M.turns(client, thread, function(turns, err) cb(turns and M.blocks(turns), err) end)
end

function M.read(client, cb)
	client:request("thread/read", { threadId = client.thread, includeTurns = not client.paginated }, function(res, err)
		if err then return cb(nil, err) end
		M.turns(client, res.thread, cb)
	end)
end

function M.detail(blocks, query)
	local parts = {}
	for _, block in ipairs(blocks) do
		local c = block.call
		if c and c.id == query.callId then return query.diffOnly and (c.diff or "") or c.text end
		local text = c and (c.name .. " " .. (c.args.command or c.args.path or "") .. "\n" .. c.text) or block.text
		table.insert(parts, ("%s\n%s"):format(block.role, text))
	end
	if not query.callId then return table.concat(parts, "\n\n") end
end

return M
