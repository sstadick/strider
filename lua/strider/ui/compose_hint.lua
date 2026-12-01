local state = require("strider.state")
local ns = vim.api.nvim_create_namespace("strider-compose-hint")
local separator = " · "
local rex_config = vim.env.REX_CONFIG or vim.fs.joinpath(vim.env.XDG_CONFIG_HOME or
	vim.fs.joinpath(vim.uv.os_homedir(), ".config"), "rex", "init.lua")
local rex_paste = vim.env.REX_BLOCK and vim.uv.fs_stat(vim.fs.joinpath(vim.fs.dirname(rex_config), "strider_clipboard.py"))

local M = {}

local function actions()
	local clarify = state.peek_pending_clarify()
	if clarify then
		local prompt = clarify.kind == "plan_proposal" and "Approve/edit plan" or "Answer clarify"
		return { prompt, "<C-s> send", "<Esc><Esc> reject" }
	end
	if state.peek_pending_request() then
		return { "Turn in flight", "type steer text", "<C-s> send steer", ":StriderStop cancel" }
	end
	local paste = rex_paste and "⌘⇧V Scrawl/screenshot" or "<C-v> screenshot"
	return { "<C-s> send prompt", "/sessions chat history", "/backends", "/models switch model", "/thinking [level] reasoning", "Shift-Tab cycle",
		"while Working <C-s> steers", paste, "gR RO" }
end

local function layout(items, width)
	local rows = {}
	local line = ""
	for _, item in ipairs(items) do
		-- Keep a shortcut and its label together whenever they fit on one row.
		local parts = vim.fn.strdisplaywidth(item) > width and vim.split(item, " ") or { item }
		for i, part in ipairs(parts) do
			if vim.fn.strdisplaywidth(part) > width then
				-- Let Neovim soft-wrap when even a single word exceeds the split.
				return { virt_text = { { table.concat(items, separator), "Comment" } }, virt_text_pos = "inline" }
			end
			local joined = line == "" and part or line .. (i == 1 and separator or " ") .. part
			if vim.fn.strdisplaywidth(joined) > width then
				rows[#rows + 1] = { { line, "Comment" } }
				line = part
			else
				line = joined
			end
		end
	end
	rows[#rows + 1] = { { line, "Comment" } }
	return { virt_text = table.remove(rows, 1), virt_text_pos = "overlay", virt_lines = rows }
end

function M.render(buf)
	if not vim.api.nvim_buf_is_valid(buf) then return end
	vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
	if vim.api.nvim_buf_line_count(buf) ~= 1 or vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] ~= "" then return end

	local width
	for _, win in ipairs(vim.fn.win_findbuf(buf)) do
		local info = vim.fn.getwininfo(win)[1]
		width = math.min(width or math.huge, info.width - info.textoff)
	end
	if not width then return end
	local items = actions()
	local session = state.get_session("main")
	if session and session.chat_read_only then table.insert(items, 1, "RO") end
	vim.api.nvim_buf_set_extmark(buf, ns, 0, 0, layout(items, width))
end

return M
