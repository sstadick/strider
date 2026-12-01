local M = {}
local active, selected, load_theme
local cache, loading, owned = {}, {}, {}
local group = vim.api.nvim_create_augroup("StriderChatTheme", { clear = true })

-- Strider's extmarks and render-markdown's decorations use the secondary
-- colorscheme's own text, diff, selection and syntax colors.
local links = {
	NormalNC = "Normal", SignColumn = "Normal", Folded = "Comment", NormalFloat = "CursorLine",
	WinBarNC = "WinBar", StatusLineNC = "StatusLine",
	RenderMarkdownCode = "ColorColumn", RenderMarkdownCodeInline = "ColorColumn",
	RenderMarkdownCodeBorder = "ColorColumn", RenderMarkdownBullet = "Comment", RenderMarkdownLink = "Underlined",
	StriderLogAssistant = "Comment", StriderLogThinking = "Comment", StriderLogUser = "Title",
	StriderLogUserBg = "CursorLine", StriderLogAssistantBg = "Normal", StriderLogTool = "Normal",
	StriderLogPath = "Directory", StriderLogMuted = "Comment", StriderLogSteer = "DiagnosticWarn",
	StriderLogFollowup = "Special", StriderLogError = "DiagnosticError", StriderLogErrorBg = "DiffDelete",
	StriderLogToolOutput = "Comment", StriderLogToolOutputMeta = "Comment", StriderLogToolOutputEllipsis = "Comment",
	StriderLogToolOutputGutter = "NonText", StriderLogToolOutputError = "DiagnosticError",
	StriderLogDiffAdd = "DiffAdd", StriderLogDiffRemove = "DiffDelete", StriderLogDiffAddSign = "DiffAdd",
	StriderLogDiffRemoveSign = "DiffDelete", StriderLogDiffLineNumber = "LineNr", StriderLogDiffGutter = "NonText",
	StriderLogDiffContext = "Comment", StriderLogDiffStats = "Comment",
	StriderComposeWorking = "WinBar", StriderComposeWorkingSoft = "Comment", StriderComposeWorkingShine = "Title",
}

function M.apply(win)
	local buf = vim.api.nvim_win_get_buf(win)
	local themed = vim.b[buf].strider_chat_themed
	if themed and selected and not active and not loading[selected] then load_theme(selected) end
	local current = vim.api.nvim_get_hl_ns({ winid = win })
	if active and themed then
		if current ~= active then
			if not owned[current] then vim.w[win].strider_previous_hl_ns = current end
			vim.api.nvim_win_set_hl_ns(win, active)
		end
	elseif owned[current] then
		vim.api.nvim_win_set_hl_ns(win, vim.w[win].strider_previous_hl_ns or -1)
		vim.w[win].strider_previous_hl_ns = nil
	end
end

local function refresh()
	for _, win in ipairs(vim.api.nvim_list_wins()) do M.apply(win) end
end

local function install(name, result)
	loading[name] = nil
	if selected ~= name then return end
	local ok, theme = pcall(vim.json.decode, result.stdout or "")
	if result.code ~= 0 or not ok or type(theme) ~= "table" or not theme.Normal then
		loading[name] = "failed"
		vim.notify("Strider could not load chat colorscheme " .. name, vim.log.levels.WARN)
		return
	end
	local ns = vim.api.nvim_create_namespace("strider-chat-theme-" .. name)
	for hl, spec in pairs(theme) do vim.api.nvim_set_hl(ns, hl, spec) end
	for hl, target in pairs(links) do vim.api.nvim_set_hl(ns, hl, { link = target }) end
	cache[name], owned[ns], active = ns, true, ns
	refresh()
end

load_theme = function(name)
	loading[name] = "loading"
	local script = vim.api.nvim_get_runtime_file("lua/strider/ui/read_chat_theme.lua", false)[1]
	local request = { name = name, runtimepath = vim.opt.runtimepath:get(), packpath = vim.opt.packpath:get(),
		background = vim.o.background, rgb = vim.o.termguicolors }
	vim.system({ vim.v.progpath, "-u", "NONE", "-i", "NONE", "-n", "--headless", "-l", script },
		{ stdin = vim.json.encode(request), text = true, timeout = 5000 }, vim.schedule_wrap(function(result) install(name, result) end))
end

function M.setup(name)
	if name ~= false and (type(name) ~= "string" or not name:match("^[%w_.-]+$")) then
		error("chat_theme must be false, 'codex', or a colorscheme name")
	end
	if loading[name] == "failed" then loading[name] = nil end
	selected, active = name, cache[name]
	vim.api.nvim_clear_autocmds({ group = group })
	if name then
		vim.api.nvim_create_autocmd({ "BufWinEnter", "BufEnter", "WinEnter" }, {
			group = group,
			callback = function() M.apply(vim.api.nvim_get_current_win()) end,
		})
	end
	refresh()
end

return M
