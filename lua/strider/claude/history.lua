local M = {}
local lanes = require("strider.agent.lanes")

M.context_start = "[Strider conversation carried from another backend]"
M.context_end = "[End of carried conversation]"

function M.directory(cwd)
	local home = vim.env.CLAUDE_CONFIG_DIR or vim.fs.joinpath(vim.uv.os_homedir(), ".claude")
	return vim.fs.joinpath(home, "projects", (cwd:gsub("[^%w]", "-")))
end

function M.path(cwd, id)
	if type(id) == "string" and id:match("^[%x%-]+$") then return vim.fs.joinpath(M.directory(cwd), id .. ".jsonl") end
end

local function text(parts)
	if type(parts) == "string" then return parts end
	local lines = {}
	for _, p in ipairs(parts or {}) do
		if p.type == "text" then
			table.insert(lines, p.text)
		elseif p.type == "image" then
			table.insert(lines, "[image]")
		end
	end
	return table.concat(lines, "\n")
end
M.text = text

function M.call(part)
	local names = { Read = "read", Write = "write", Edit = "edit", Bash = "bash", Grep = "grep", Glob = "find" }
	local args = vim.tbl_extend("force", {}, part.input or {})
	args.path = args.file_path or args.path
	args.oldText, args.newText = args.old_string, args.new_string
	return { id = part.id, name = names[part.name] or part.name, args = args, status = "done" }
end

function M.content(row)
	local parts = row.message.content
	if type(parts) == "string" then parts = { { type = "text", text = parts } } end
	local out, inherited = {}, false
	for _, p in ipairs(parts or {}) do
		if row.type == "user" and p.text == M.context_start then
			inherited = true
		elseif inherited and p.text == M.context_end then
			inherited = false
		elseif not inherited and p.text ~= lanes.read_only_instruction and p.text ~= lanes.write_instruction then
			if not (row.type == "user" and p.text and p.text:match("^%[Strider review summary .+%]$")) then
				table.insert(out, p)
			end
		end
	end
	return out
end

local function append(row, blocks, calls)
	local parts = M.content(row)
	for _, p in ipairs(parts or {}) do
		if p.type == "text" or p.type == "image" then
			table.insert(blocks, { role = row.type, text = p.text or "[image]" })
		elseif p.type == "thinking" and p.thinking then
			table.insert(blocks, { role = "thinking", text = p.thinking })
		elseif p.type == "tool_use" then
			local call = M.call(p)
			calls[p.id] = call
			table.insert(blocks, { role = "tool", call = call })
		elseif p.type == "tool_result" and calls[p.tool_use_id] then
			local call = calls[p.tool_use_id]
			call.text = text(p.content)
			call.status = p.is_error and "error" or "done"
			call.preview = require("strider.ui.tool_log").preview(call.text, false)
		end
	end
end

function M.rows(cwd, id)
	local path = M.path(cwd, id)
	local f = path and io.open(path, "r")
	if not f then return {} end
	local rows, last = {}, nil
	for line in f:lines() do
		local ok, r = pcall(vim.json.decode, line, { luanil = { object = true } })
		if ok and type(r) == "table" and r.uuid and not r.isSidechain then
			rows[r.uuid] = r
			if r.message and (r.type == "user" or r.type == "assistant") then last = r.uuid end
		end
	end
	f:close()
	local chain = {}
	while last and rows[last] do
		local r = rows[last]
		rows[last], last = nil, r.parentUuid
		if r.message and not r.isMeta then table.insert(chain, r) end
	end
	local rows = {}
	for i = #chain, 1, -1 do
		table.insert(rows, chain[i])
	end
	return rows
end

function M.blocks(cwd, id)
	local blocks, calls = {}, {}
	for _, row in ipairs(M.rows(cwd, id)) do
		append(row, blocks, calls)
	end
	return blocks
end

function M.export_rows(rows)
	local out = {}
	for _, row in ipairs(rows) do
		local content = {}
		for _, p in ipairs(M.content(row)) do
			if p.type == "text" then
				table.insert(content, { type = "text", text = p.text })
			elseif p.type == "image" and p.source and p.source.type == "base64" then
				table.insert(content, { type = "image", mimeType = p.source.media_type, data = p.source.data })
			elseif p.type == "tool_use" then
				table.insert(
					content,
					{ type = "text", text = "Tool call: " .. p.name .. " " .. vim.json.encode(p.input) }
				)
			elseif p.type == "tool_result" then
				local result = text(p.content)
				if #result > 8192 then result = vim.fn.strcharpart(result, 0, 8192) .. "\n[…]" end
				table.insert(content, { type = "text", text = "Tool result: " .. result })
			end
		end
		if #content > 0 then table.insert(out, { role = row.type, content = content }) end
	end
	return out
end

function M.export(cwd, id) return M.export_rows(M.rows(cwd, id)) end

function M.list(cwd)
	local dir, items = M.directory(cwd), {}
	if not vim.uv.fs_stat(dir) then return items end
	for name, kind in vim.fs.dir(dir) do
		local id = name:match("^([%x%-]+)%.jsonl$")
		if id and kind == "file" then
			local stat = vim.uv.fs_stat(M.path(cwd, id))
			if stat then table.insert(items, { id = id, time = stat.mtime.sec }) end
		end
	end
	table.sort(items, function(a, b) return a.time > b.time end)
	return items
end

return M
