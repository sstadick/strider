local diff = require("strider.log.diff")
local tools = require("strider.rpc.tools")
local M = {}

function M.add(block, call, cwd)
	block = block or { role = "tools", changes = true, calls = {}, files = {}, by_path = {} }
	local path = vim.fs.normalize(tools.absolute_path({ cwd = cwd }, call.args.path), { expand_env = false })
	local file = block.by_path[path]
	if not file then
		file = { path = path, label = (vim.fs.relpath(cwd, path) or path):gsub("%c", " "), calls = {} }
		block.by_path[path] = file
		table.insert(block.files, file)
	end
	table.insert(file.calls, call)
	table.insert(block.calls, call)
	return block
end

-- Pi numbers context and deletions in the old file, and additions in the new
-- file. Keep the cumulative shift across the omitted context between hunks.
local function hunks(call)
	local result, hunk, next_line, shift = {}, nil, call.first_line or 1, 0
	local unified_diff = false
	for _, raw in ipairs(diff.content_lines(call.diff)) do
		local unified = raw:match("^@@ %-%d+,?%d* %+(%d+)")
		if unified or raw:match("^%s*%.%.%.%s*$") then
			hunk = nil
			next_line = tonumber(unified) or next_line
			if unified then unified_diff = true end
		elseif raw ~= "…" and not raw:match("^%+%+%+ ") and not raw:match("^%-%-%- ") then
			local sign, number = raw:match("^([ +%-])%s*(%d+) ")
			sign = sign or raw:sub(1, 1)
			local line = not unified_diff and tonumber(number) or nil
			if line and sign ~= "+" then line = line + shift end
			line = math.max(1, line or next_line)
			if not hunk then
				hunk = { lines = {}, targets = {} }
				table.insert(result, hunk)
			end
			if sign == "+" or sign == "-" then hunk.changed = hunk.changed or line end
			table.insert(hunk.lines, raw)
			table.insert(hunk.targets, line)
			shift = shift + (sign == "+" and 1 or sign == "-" and -1 or 0)
			next_line = line + (sign == "-" and 0 or 1)
		end
	end
	return result
end

local function totals(calls)
	local added, removed, done, known, failed, pending = 0, 0, 0, 0, 0, 0
	for _, c in ipairs(calls) do
		if c.status == "running" then pending = pending + 1
		elseif c.status ~= "done" then failed = failed + 1
		else
			done = done + 1
			if c.added then
				known = known + 1
				added, removed = added + c.added, removed + c.removed
			end
		end
	end
	local stats = known > 0 and (" (+%d -%d%s)"):format(added, removed, known < done and " reported" or "") or ""
	return stats, done, failed, pending
end

local function append_call(block, rows, file, c)
	c.offset, c.decor = #rows, { diffs = {} }
	local function append(text, line)
		block.targets[#rows] = { path = file.path, line = line or 1, call = c }
		rows[#rows + 1] = text
	end
	if c.status == "done" and c.diff then
		for _, h in ipairs(hunks(c)) do
			append("    @@ line " .. (h.changed or h.targets[1]), h.changed or h.targets[1])
			local lines, details = diff.render(table.concat(h.lines, "\n"))
			table.insert(c.decor.diffs, { offset = #rows, rows = details, lang = tools.language_for_path(file.path) })
			for i = 1, #lines - 1 do append(lines[i], h.targets[i]) end
		end
		if c.truncated then
			append("    … load remaining diff")
			block.targets[#rows - 1].detail = true
		end
	elseif c.status == "error" or c.status == "interrupted" then
		local label = c.status == "error" and "Failed" or "Interrupted"
		append("    ✗ " .. label .. (c.diagnostic and (" · " .. c.diagnostic) or ""), c.first_line)
	else
		local label = c.status == "running" and "Working…" or c.name == "write" and "Written" or "Edited"
		append("    " .. label, c.first_line)
	end
	c.last = #rows - 1
end

function M.rows(block)
	local rows = { "" }
	block.targets, block.inner_folds = {}, {}
	local changed = 0
	for _, file in ipairs(block.files) do
		local stats, done, failed = totals(file.calls)
		if done > 0 then changed = changed + 1 end
		file.first = #rows
		local first_call = file.calls[1]
		local target = { path = file.path, call = first_call, line = first_call.first_line or 1, file = true }
		block.targets[file.first] = target
		rows[#rows + 1] = "  " .. file.label .. stats
		for _, c in ipairs(file.calls) do append_call(block, rows, file, c) end
		if not first_call.first_line and block.targets[file.first + 1] then target.line = block.targets[file.first + 1].line end
		file.last = #rows - 1
		if failed == 0 and file.last > file.first then table.insert(block.inner_folds, file) end
	end
	local stats, _, failed, pending = totals(block.calls)
	local count = pending > 0 and #block.files or changed
	if count > 0 then
		rows[1] = ("• %s %d %s%s"):format(pending > 0 and "Editing" or "Edited", count, count == 1 and "file" or "files", stats)
	else
		rows[1] = "• File changes"
	end
	return rows, failed == 0
end

return M
