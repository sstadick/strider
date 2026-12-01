local M = {}

local CONCEAL_CURSOR = "nvic"
local CONCEAL_LEVEL = 3
local augroup = vim.api.nvim_create_augroup("StriderMarkdownRender", { clear = false })

local render_config = {
	anti_conceal = { enabled = false },
	heading = { sign = false, icons = { "" }, position = "inline", backgrounds = { "Bold" }, foregrounds = { "Bold" } },
	code = {
		sign = false, language_icon = false, highlight_border = false, highlight_language = "Comment",
		width = "block", left_pad = 1, right_pad = 1, highlight_inline = "@markup.raw",
	},
	bullet = { icons = { "•", "◦" } },
	pipe_table = { enabled = false },
	sign = { enabled = false },
	win_options = {
		conceallevel = { rendered = CONCEAL_LEVEL },
		concealcursor = { rendered = CONCEAL_CURSOR },
	},
}

local function valid_buffer(buf)
	return buf and vim.api.nvim_buf_is_valid(buf)
end

local function valid_window(win)
	return win and vim.api.nvim_win_is_valid(win)
end

-- FileType may have attached the renderer before Strider gets the buffer.
-- Its cached config is per-buffer and survives subsequent render() calls.
local configured = setmetatable({}, { __mode = "k" })

local function apply_render_markdown_config(buf)
	local ok, state = pcall(require, "render-markdown.state")
	if not ok or type(state.get) ~= "function" or not state.config then
		return false
	end
	require("strider.ui.markdown_tables").configure_renderer(state)
	local got, config = pcall(state.get, buf, render_config)
	if not got or type(config) ~= "table" then
		return false
	end
	if not configured[config] then
		for key, fields in pairs(render_config) do
			config[key] = vim.tbl_deep_extend("force", config[key] or {}, fields)
		end
		configured[config] = true
	end
	return true
end

local function set_window_options(win)
	pcall(vim.api.nvim_set_option_value, "conceallevel", CONCEAL_LEVEL, { scope = "local", win = win })
	pcall(vim.api.nvim_set_option_value, "concealcursor", CONCEAL_CURSOR, { scope = "local", win = win })
end

local function ensure_autocmd(buf)
	if vim.b[buf].strider_markdown_render_attached then
		return
	end
	vim.b[buf].strider_markdown_render_attached = true
	vim.api.nvim_create_autocmd({ "BufWinEnter", "WinEnter" }, {
		group = augroup,
		buffer = buf,
		callback = function()
			local win = vim.api.nvim_get_current_win()
			if valid_window(win) and vim.api.nvim_win_get_buf(win) == buf then
				M.apply_to_window(win, { refresh = false })
			end
		end,
	})
end

function M.keep_conceal(buf)
	if not valid_buffer(buf) then
		return false
	end
	vim.b[buf].strider_keep_markdown_conceal = true
	require("strider.ui.markdown_tables").attach(buf)
	ensure_autocmd(buf)
	return apply_render_markdown_config(buf)
end

function M.refresh(buf, win)
	if not valid_buffer(buf) then
		return false
	end
	apply_render_markdown_config(buf)
	require("strider.ui.markdown_tables").schedule(buf)
	local ok, render_markdown = pcall(require, "render-markdown")
	if not ok or type(render_markdown.render) ~= "function" then
		return false
	end
	local ctx = { buf = buf, event = "StriderKeepConceal", config = render_config }
	if valid_window(win) then
		ctx.win = win
	end
	local rendered = pcall(render_markdown.render, ctx)
	return rendered
end

function M.apply_to_window(win, opts)
	opts = opts or {}
	if not valid_window(win) then
		return false
	end
	local buf = vim.api.nvim_win_get_buf(win)
	M.keep_conceal(buf)
	set_window_options(win)
	if opts.refresh ~= false then
		M.refresh(buf, win)
	end
	return true
end

return M
