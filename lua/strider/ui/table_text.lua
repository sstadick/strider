local M = {}

local styles = {
	strong_emphasis = "@markup.strong",
	emphasis = "@markup.italic",
	code_span = "@markup.raw",
	strikethrough = "@markup.strikethrough",
}

local function add(out, text, hl)
	if text == "" then return end
	local last = out[#out]
	if last and last[2] == hl then
		last[1] = last[1] .. text
	else
		out[#out + 1] = { text, hl }
	end
end

local function inline(node, source, out, hl)
	local kind = node:type()
	local _, start, _, finish = node:range()
	local text = source:sub(start + 1, finish)
	if kind == "emphasis_delimiter" or kind == "code_span_delimiter" then return end
	if kind == "code_span" then
		local ticks = text:match("^`+")
		return add(out, text:sub(#ticks + 1, -#ticks - 1):gsub("\\|", "|"), styles.code_span)
	end
	if kind == "backslash_escape" then return add(out, text:sub(2), hl) end
	if kind == "html_tag" and text:lower():match("^<br%s*/?>$") then return add(out, "\n", hl) end
	if kind == "inline_link" or kind == "image" then
		for child in node:iter_children() do
			if child:type() == "link_text" or child:type() == "image_description" then
				inline(child, source, out, "@markup.link")
				return
			end
		end
	end
	hl = styles[kind] or hl
	local pos = start
	for child in node:iter_children() do
		local _, first, _, last = child:range()
		add(out, source:sub(pos + 1, first), hl)
		inline(child, source, out, hl)
		pos = last
	end
	add(out, source:sub(pos + 1, finish), hl)
end

function M.parse(text)
	local ok, parser = pcall(vim.treesitter.get_string_parser, text, "markdown_inline")
	if not ok then return { { text, "Normal" } } end
	local out = {}
	local parsed, trees = pcall(parser.parse, parser)
	if not parsed or not trees[1] then return { { text, "Normal" } } end
	inline(trees[1]:root(), text, out, "Normal")
	return out
end

function M.width(chunks)
	local text = {}
	for _, chunk in ipairs(chunks) do
		text[#text + 1] = chunk[1]
	end
	local width = 0
	for line in (table.concat(text) .. "\n"):gmatch("(.-)\n") do
		width = math.max(width, vim.fn.strdisplaywidth(line))
	end
	return width
end

local function glyphs(chunks)
	local out = {}
	for _, chunk in ipairs(chunks) do
		for i = 0, vim.fn.strchars(chunk[1], true) - 1 do
			out[#out + 1] = { vim.fn.strcharpart(chunk[1], i, 1, true), chunk[2] }
		end
	end
	return out
end

function M.wrap(chunks, width)
	local lines, line, size, space = {}, {}, 0, nil
	local function flush(stop)
		local row = {}
		for i = 1, stop or #line do
			add(row, line[i][1], line[i][2])
		end
		lines[#lines + 1] = row
		line = stop and vim.list_slice(line, stop + 2) or {}
		size, space = M.width(line), nil
	end
	for _, glyph in ipairs(glyphs(chunks)) do
		local char, count = glyph[1], vim.fn.strdisplaywidth(glyph[1])
		if char == "\n" then
			flush()
		else
			if size + count > width and #line > 0 then flush(space and space - 1) end
			if char ~= " " or #line > 0 then
				line[#line + 1], size = glyph, size + count
				if char == " " then space = #line end
			end
		end
	end
	if #line > 0 or #lines == 0 then flush() end
	return lines
end

return M
