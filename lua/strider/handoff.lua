-- Only user-visible conversation goes across providers. Native tool calls become
-- observations, so the new model never receives a dangling executable tool call.
local M = {}
local lanes = require("strider.agent.lanes")

local function note(messages, text)
	table.insert(messages, { role = "assistant", content = { { type = "text", text = text } } })
end

local function tool_note(messages, label, text)
	if not text or text == "" then return end
	if #text > 8192 then
		local count = vim.fn.strchars(text)
		if count > 8192 then
			text = vim.fn.strcharpart(text, 0, 4000) .. "\n[…]\n" .. vim.fn.strcharpart(text, count - 4000)
		end
	end
	note(messages, label .. "\n" .. text)
end

local function source_text(text)
	if not vim.startswith(text, "Prompt request: ") then return text end
	text = text:sub(#"Prompt request: " + 1)
	if vim.startswith(text, "Read-only chat mode is enabled.\n") then
		return text:match("\n\nUser request:\n(.*)$") or text
	end
	return text
end

function M.from_pi(rows)
	local out = {}
	for _, row in ipairs(rows) do
		local content = type(row.content) == "string" and { { type = "text", text = row.content } } or row.content or {}
		local parts = {}
		for _, p in ipairs(content) do
			if p.type == "text" and p.text ~= "" then
				table.insert(parts, { type = "text", text = row.role == "user" and source_text(p.text) or p.text })
			elseif p.type == "image" and row.role == "user" then table.insert(parts, p)
			elseif p.type == "toolCall" then
				table.insert(parts, { type = "text", text = "Tool call: " .. p.name .. " " .. vim.json.encode(p.arguments or {}) })
			end
		end
		if (row.role == "user" or row.role == "assistant") and #parts > 0 then
			table.insert(out, { role = row.role, content = parts })
		elseif row.role == "toolResult" then
			for _, part in ipairs(parts) do tool_note(out, "Tool result: " .. row.toolName, part.text) end
		elseif row.role == "custom" and row.customType == "strider-review-summary" then
			for _, part in ipairs(parts) do note(out, part.text) end
		elseif row.summary then note(out, row.summary) end
	end
	return out
end

local function local_image(path)
	local stat = vim.uv.fs_stat(path)
	if not stat or stat.type ~= "file" then return end
	local file = io.open(path, "rb")
	if not file then return end
	local header = file:read(12) or ""
	local mime
	if vim.startswith(header, "\137PNG\r\n\26\n") then mime = "image/png"
	elseif vim.startswith(header, "\255\216\255") then mime = "image/jpeg"
	elseif vim.startswith(header, "GIF87a") or vim.startswith(header, "GIF89a") then mime = "image/gif"
	elseif header:sub(1, 4) == "RIFF" and header:sub(9) == "WEBP" then mime = "image/webp" end
	local data = mime and vim.base64.encode(header .. file:read("*a"))
	file:close()
	if mime then return { type = "image", mimeType = mime, data = data } end
end

local function image(part)
	if part.type == "image" then
		local mime, data = (part.url or ""):match("^data:(image/[%w.+%-]+);base64,(.+)$")
		if mime then return { type = "image", mimeType = mime, data = data } end
	elseif part.type == "localImage" then
		local attachment = local_image(part.path)
		if attachment then return attachment end
	end
	return { type = "text", text = "[Previous image unavailable]" }
end

function M.from_codex(turns)
	local out = {}
	for _, t in ipairs(turns) do
		for _, item in ipairs(t.items or {}) do
			if item.type == "userMessage" then
				local parts = {}
				for i, p in ipairs(item.content or {}) do
					if p.type == "text" then
						if i ~= 1 or (p.text ~= lanes.read_only_instruction and p.text ~= lanes.write_instruction) then
							table.insert(parts, { type = "text", text = p.text })
						end
					elseif p.type == "image" or p.type == "localImage" then table.insert(parts, image(p)) end
				end
				if #parts > 0 then table.insert(out, { role = "user", content = parts }) end
			elseif item.type == "agentMessage" then note(out, item.text)
			else
				for _, call in ipairs(require("strider.codex.history").tools(item)) do
					tool_note(out, "Tool " .. call.name .. " " .. vim.json.encode(call.args), call.text ~= "" and call.text or call.status)
				end
			end
		end
	end
	return out
end

function M.blocks(messages)
	local out = {}
	for _, m in ipairs(messages or {}) do
		local text = vim.tbl_map(function(p) return p.text or "[image]" end, m.content)
		table.insert(out, { role = m.role, text = table.concat(text, "\n") })
	end
	return out
end

function M.codex_items(messages)
	local items = {}
	for _, m in ipairs(messages) do
		local parts = {}
		for _, p in ipairs(m.content) do
			if p.type == "image" then
				table.insert(parts, { type = "input_image", image_url = "data:" .. p.mimeType .. ";base64," .. p.data })
			else table.insert(parts, { type = m.role == "assistant" and "output_text" or "input_text", text = p.text }) end
		end
		table.insert(items, { type = "message", role = m.role, content = parts })
	end
	return items
end

return M
