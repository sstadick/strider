local tools = require("strider.rpc.tools")
local output = require("strider.ui.tool_log")
local diff = require("strider.log.diff")
local groups = require("strider.ui.highlights").groups

local M = {}
local exploration = { read = true, grep = true, find = true, ls = true }

function M.explores(name)
	return exploration[name] == true
end

function M.describe(call)
	local args = call.args or {}
	if call.name == "read" then
		local start, limit = tonumber(args.offset) or 1, tonumber(args.limit)
		return string.format("read %s:%d%s", args.path or "", start, limit and ("-" .. (start + limit - 1)) or "")
	end
	if call.name == "bash" then return args.command or "bash" end
	if call.name == "strider_vim" then return args.intent or "" end
	return vim.trim(call.name .. " " .. (tools.format_tool_args(call.name, args) or args.path or ""))
end

local function short(text)
	return vim.fn.strcharpart((text or ""):gsub("%s+", " "), 0, 160)
end

local function exploration_title(calls)
	local files, searches, lists, running = {}, 0, 0, false
	for _, call in ipairs(calls) do
		running = running or call.status == "running"
		if call.name == "read" then files[(call.args or {}).path or call.id] = true
		elseif call.name == "ls" then lists = lists + 1
		else searches = searches + 1 end
	end
	local parts = {}
	local function count(n, one, many)
		if n > 0 then parts[#parts + 1] = n .. " " .. (n == 1 and one or many) end
	end
	count(vim.tbl_count(files), "file", "files")
	count(searches, "search", "searches")
	count(lists, "listing", "listings")
	return (running and "• Exploring " or "• Explored ") .. table.concat(parts, " · ")
end

local function title(block)
	local c = block.calls[1]
	if block.explore then return exploration_title(block.calls) end
	if c.name == "bash" then return (c.status == "running" and "• Running " or "• Ran ") .. short(M.describe(c)) end
	if c.name == "strider_vim" then return "• Vim: " .. short(M.describe(c)) end
	if c.name == "edit" or c.name == "write" then
		local stats = ""
		if c.added then
			stats = string.format(" (+%d -%d)", c.added, c.removed)
		end
		return (c.name == "edit" and "• Edited " or "• Wrote ") .. short((c.args or {}).path) .. stats
	end
	return "• " .. (c.name == "subagent" and "Delegated " or "Ran ") .. short(M.describe(c))
end

local function add_result(rows, call, decor)
	if call.name == "bash" and call.status == "error" then return end
	local lang = tools.language_for_path((call.args or {}).path)
	if call.diff then
		local lines, details = diff.render(call.diff)
		decor.diff = { offset = #rows, rows = details, lang = lang }
		vim.list_extend(rows, lines, 1, #lines - 1)
	elseif call.preview and (tools.fenced_output(call.name) or tools.compact_output_opts(call.name)) then
		local lines, roles = output.output_rows(call.preview, lang, tools.compact_output_opts(call.name))
		decor.output = { offset = #rows, lines = lines, roles = roles }
		vim.list_extend(rows, lines)
	end
end

function M.rows(block)
	if block.changes then return require("strider.ui.turn_changes").rows(block) end
	if block.role == "thinking" then
		local rows = { "• Thought" }
		for _, line in ipairs(vim.split(block.text or "", "\n", { plain = true })) do rows[#rows+1] = "  " .. line end
		return rows, true
	end
	block.thought_ranges = {}
	block.inner_folds = block.thought_ranges
	local rows = { title(block) }
	local fold = block.explore or block.calls[1].name == "bash"
	for _, call in ipairs(block.calls) do
		call.offset = #rows
		if block.explore then rows[#rows + 1] = "  └ " .. short(M.describe(call)) end
		call.decor = {}
		add_result(rows, call, call.decor)
		if call.status == "error" or call.status == "interrupted" then
			local label = call.status == "error" and "Failed" or "Interrupted"
			if call.exit then label = label .. " (exit " .. call.exit .. ")" end
			rows[#rows + 1] = "  ✗ " .. label .. (call.diagnostic and (" · " .. short(call.diagnostic)) or "")
			fold = false
		elseif call.name == "bash" and call.status == "running" then
			fold = false
		end
		call.last = #rows - 1
		for _, thought in ipairs(call.thoughts or {}) do
			local first = #rows
			rows[#rows + 1] = "  • Thought"
			for _, line in ipairs(vim.split(thought.text, "\n", { plain = true })) do rows[#rows + 1] = "    " .. line end
			thought.first, thought.last = first, #rows - 1
			table.insert(block.thought_ranges, thought)
		end
	end
	return rows, fold and #rows > 1
end

local diff_groups = {}
for _, key in ipairs({ "add", "remove", "context", "add_sign", "remove_sign", "line_number", "gutter" }) do
	diff_groups[key] = groups["log_diff_" .. key]
end

function M.decorate(buf, ns, start, block)
	if block.role == "thinking" then
		vim.api.nvim_buf_set_extmark(buf, ns, start, 0, { end_row = start + #block.rows, hl_group = groups.log_thinking, end_right_gravity = false })
		return
	end
	for _, c in ipairs(block.calls) do
		local p = c.decor.output
		if p then output.highlight_output(buf, start + p.offset, p.roles, p.lines) end
		for _, d in ipairs(c.decor.diffs or { c.decor.diff }) do
			diff.highlight_rows(buf, ns, start + d.offset, d.rows, diff_groups)
			diff.highlight_syntax(buf, ns, start + d.offset, d.rows, d.lang)
		end
		local path = not block.changes and (c.args or {}).path
		local row = block.explore and c.offset or 0
		local col = path and block.rows[row + 1]:find(path, 1, true)
		if col then
			vim.api.nvim_buf_set_extmark(buf, ns, start + row, col - 1, { end_col = col - 1 + #path, hl_group = groups.log_path })
		end
		if c.status == "error" or c.status == "interrupted" then
			vim.api.nvim_buf_set_extmark(buf, ns, start + c.last, 0, { line_hl_group = groups.log_error })
		end
	end
	for _, file in ipairs(block.files or {}) do
		vim.api.nvim_buf_set_extmark(buf, ns, start + file.first, 2, { end_col = 2 + #file.label, hl_group = groups.log_path })
	end
	for _, t in ipairs(block.thought_ranges or {}) do
		vim.api.nvim_buf_set_extmark(buf, ns, start + t.first, 0, {
			end_row = start + t.last + 1, hl_group = groups.log_thinking, end_right_gravity = false,
		})
	end
end

return M
