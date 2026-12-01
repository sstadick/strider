local layout = require("strider.ui.table_layout")
local M = {}
local namespace = vim.api.nvim_create_namespace("strider-markdown-tables")
local group = vim.api.nvim_create_augroup("StriderMarkdownTables", { clear = true })
local buffers, query = {}, nil

local function in_table(ctx)
	if not buffers[ctx.buf] then return false end
	local row, col = ctx.root:range()
	local parser = vim.treesitter.get_parser(ctx.buf, "markdown")
	for _, tree in ipairs(parser:parse()) do
		local node = tree:root():named_descendant_for_range(row, col, row, col)
		while node do
			if node:type() == "pipe_table" then return true end
			node = node:parent()
		end
	end
	return false
end

-- Inline virtual icons/padding would otherwise leak out of concealed source
-- rows. Delegate unchanged outside Strider tables, including user handlers.
function M.configure_renderer(state)
	if M.renderer_handler and state.custom_handlers.markdown_inline == M.renderer_handler then return end
	local previous = state.custom_handlers.markdown_inline
	local builtin = require("render-markdown.handler.markdown_inline")
	M.renderer_handler = {
		parse = function(ctx)
			if in_table(ctx) then return {} end
			local marks = previous and previous.parse(ctx) or {}
			if not previous or previous.extends then vim.list_extend(marks, builtin.parse(ctx)) end
			return marks
		end,
	}
	state.custom_handlers.markdown_inline = M.renderer_handler
end

local function available_width(buf)
	local width
	for _, win in ipairs(vim.fn.win_findbuf(buf)) do
		local info = vim.fn.getwininfo(win)[1]
		local current = vim.api.nvim_win_get_width(win) - (info and info.textoff or 0) - 1
		width = width and math.min(width, current) or current
	end
	return width and math.max(4, width)
end

local function table_marks(buf, node, width, marks)
	local source, positions = {}, {}
	for child in node:iter_children() do
		if child:type():match("^pipe_table_") then
			local row, col = child:range()
			source[#source + 1] = vim.trim(vim.treesitter.get_node_text(child, buf))
			positions[#positions + 1] = { row, col }
		end
	end
	if #source < 2 then return end
	local indent = math.min(positions[1][2], math.floor(width / 4))
	local display, top = layout.render(source, width - indent)
	if not display then return end
	for i, lines in ipairs(display) do
		for _, line in ipairs(lines) do
			table.insert(line, 1, { string.rep(" ", indent), "Normal" })
		end
		local row = positions[i][1]
		local original = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1]
		marks[#marks + 1] = {
			row,
			{
				end_col = #original,
				conceal = "",
				priority = 1000,
				virt_text = lines[1],
				virt_text_pos = "overlay",
				virt_lines = vim.list_slice(lines, 2),
			},
		}
	end
	if top then
		table.insert(top, 1, { string.rep(" ", indent), "Normal" })
		marks[#marks + 1] = { positions[1][1], { virt_lines = { top }, virt_lines_above = true } }
	end
end

function M.refresh(buf)
	local cache = buffers[buf]
	if not cache or not vim.api.nvim_buf_is_valid(buf) then return end
	local width, tick = available_width(buf), vim.api.nvim_buf_get_changedtick(buf)
	if not width or (cache.width == width and cache.tick == tick) then return end
	local ok, parser = pcall(vim.treesitter.get_parser, buf, "markdown")
	if not ok then return end
	query = query or vim.treesitter.query.parse("markdown", "(pipe_table) @table")
	local marks = {}
	for _, tree in ipairs(parser:parse()) do
		for _, node in query:iter_captures(tree:root(), buf) do
			table_marks(buf, node, width, marks)
		end
	end
	vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
	for _, mark in ipairs(marks) do
		vim.api.nvim_buf_set_extmark(buf, namespace, mark[1], 0, mark[2])
	end
	cache.width, cache.tick = width, tick
end

function M.schedule(buf)
	local cache = buffers[buf]
	if not cache or cache.pending then return end
	cache.pending = true
	vim.defer_fn(function()
		cache.pending = nil
		if buffers[buf] == cache then M.refresh(buf) end
	end, 40)
end

function M.attach(buf)
	if buffers[buf] then return end
	buffers[buf] = {}
	vim.api.nvim_buf_attach(buf, false, {
		on_lines = function() M.schedule(buf) end,
		on_detach = function() buffers[buf] = nil end,
	})
	M.schedule(buf)
end

vim.api.nvim_create_autocmd({ "WinResized", "WinClosed", "BufWinEnter" }, {
	group = group,
	callback = function()
		for buf in pairs(buffers) do
			M.schedule(buf)
		end
	end,
})

return M
