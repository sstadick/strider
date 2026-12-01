local text = require("strider.ui.table_text")
local M = {}

function M.cells(row)
	row = vim.trim(row)
	local cells, start, escaped = {}, 1, false
	for i = 1, #row do
		local char = row:sub(i, i)
		if char == "|" and not escaped then
			cells[#cells + 1], start = vim.trim(row:sub(start, i - 1)), i + 1
		end
		escaped = char == "\\" and not escaped
	end
	cells[#cells + 1] = vim.trim(row:sub(start))
	if row:sub(1, 1) == "|" then table.remove(cells, 1) end
	if start == #row + 1 then table.remove(cells) end
	return cells
end

local function columns(rows, budget)
	local natural = {}
	for _, row in ipairs(rows) do
		for col, cell in ipairs(row) do
			natural[col] = math.max(natural[col] or 1, text.width(cell))
		end
	end
	local low, high = 1, math.max(unpack(natural))
	while low < high do
		local cap, total = math.ceil((low + high) / 2), 0
		for _, width in ipairs(natural) do
			total = total + math.min(width, cap)
		end
		if total <= budget then
			low = cap
		else
			high = cap - 1
		end
	end
	local result, used = {}, 0
	for i, width in ipairs(natural) do
		result[i] = math.min(width, low)
		used = used + result[i]
	end
	for i, width in ipairs(natural) do
		if used < budget and result[i] < width then
			result[i], used = result[i] + 1, used + 1
		end
	end
	return result
end

local function border(widths, left, joint, right)
	local parts = {}
	for _, width in ipairs(widths) do
		parts[#parts + 1] = string.rep("─", width + 2)
	end
	return { { left .. table.concat(parts, joint) .. right, "Comment" } }
end

local function row_lines(cells, widths, header, align)
	local wrapped, height = {}, 1
	for i, cell in ipairs(cells) do
		wrapped[i] = text.wrap(cell, widths[i])
		height = math.max(height, #wrapped[i])
	end
	local lines = {}
	for n = 1, height do
		local line = { { "│", "Comment" } }
		for i, width in ipairs(widths) do
			local chunks = wrapped[i][n] or {}
			local pad = math.max(0, width - text.width(chunks))
			local left = align[i] == "right" and pad or align[i] == "center" and math.floor(pad / 2) or 0
			line[#line + 1] = { string.rep(" ", left + 1), "Normal" }
			for _, chunk in ipairs(chunks) do
				line[#line + 1] = { chunk[1], header and { chunk[2], "Bold" } or chunk[2] }
			end
			line[#line + 1] = { string.rep(" ", pad - left + 1), "Normal" }
			line[#line + 1] = { "│", "Comment" }
		end
		lines[#lines + 1] = line
	end
	return lines
end

local function stacked(rows, width)
	local result, heading = {}, {}
	for i, cell in ipairs(rows[1]) do
		if i > 1 then heading[#heading + 1] = { " · ", "Comment" } end
		vim.list_extend(heading, cell)
	end
	result[1] = text.wrap(heading, width)
	result[2] = { { { string.rep("─", width), "Comment" } } }
	for r = 2, #rows do
		local lines = {}
		for c, cell in ipairs(rows[r]) do
			local chunks = vim.deepcopy(rows[1][c])
			for _, chunk in ipairs(chunks) do
				chunk[2] = "Bold"
			end
			chunks[#chunks + 1] = { ": ", "Bold" }
			vim.list_extend(chunks, cell)
			vim.list_extend(lines, text.wrap(chunks, width))
		end
		lines[#lines + 1] = { { string.rep("─", width), "Comment" } }
		result[r + 1] = lines
	end
	return result
end

-- Return one display block for each source line; the Markdown stays untouched.
function M.render(source, width)
	local rows, align = {}, {}
	local header = M.cells(source[1])
	for i, cell in ipairs(M.cells(source[2])) do
		align[i] = cell:match(":$") and (cell:match("^:") and "center" or "right") or "left"
	end
	for i, line in ipairs(source) do
		if i ~= 2 then
			local row, cells = {}, M.cells(line)
			if #cells > #header then return end
			for col = 1, #header do
				row[col] = text.parse(cells[col] or "")
			end
			rows[#rows + 1] = row
		end
	end
	if #header == 0 then return end
	local budget = width - (3 * #header + 1)
	if budget < 6 * #header then return stacked(rows, width) end
	local widths, result = columns(rows, budget), {}
	for i, row in ipairs(rows) do
		result[i == 1 and 1 or i + 1] = row_lines(row, widths, i == 1, align)
	end
	result[2] = { border(widths, "├", "┼", "┤") }
	table.insert(result[#result], border(widths, "└", "┴", "┘"))
	return result, border(widths, "┌", "┬", "┐")
end

return M
