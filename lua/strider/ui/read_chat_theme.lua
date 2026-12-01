-- Run with "nvim -u NONE -l". A colorscheme can clear highlights, set
-- 'background', and install autocmds, so load it outside the editing process.
local request = vim.json.decode(io.read("*a"))
vim.opt.runtimepath = request.runtimepath
vim.opt.packpath = request.packpath
vim.o.termguicolors = request.rgb
vim.o.background = request.background

if request.name == "codex" then
	vim.o.background = "dark"
	vim.cmd.colorscheme("default")
	local base, panel, text, muted, accent = "#17191d", "#252930", "#eceef1", "#a1a8b2", "#8abfff"
	local colors = {
		Normal = { fg = text, bg = base, ctermfg = 254, ctermbg = 234 },
		Comment = { fg = muted, ctermfg = 248 }, NonText = { fg = "#737b86", ctermfg = 244 },
		CursorLine = { bg = panel, ctermbg = 235 }, ColorColumn = { bg = "#202328", ctermbg = 235 },
		WinBar = { fg = muted, bg = base, bold = true }, StatusLine = { fg = muted, bg = panel },
		Title = { fg = text, bold = true }, Directory = { fg = accent }, Underlined = { fg = accent, underline = true },
		Visual = { bg = "#36495e" }, String = { fg = "#9cd6a6" }, Function = { fg = accent },
		Identifier = { fg = text }, Statement = { fg = "#d0b7f5" }, Type = { fg = "#8ed5cf" },
		Constant = { fg = "#edbd88" }, DiffAdd = { fg = "#a4dfad", bg = "#20382b" },
		DiffDelete = { fg = "#ffa5a8", bg = "#40282c" }, DiagnosticError = { fg = "#ffa5a8" },
	}
	for name, spec in pairs(colors) do vim.api.nvim_set_hl(0, name, spec) end
else
	vim.cmd.colorscheme(request.name)
end

-- Resolve the theme's links here. A link to a group defined only by the
-- editing colorscheme would otherwise pick up the wrong color in the chat.
local theme = vim.api.nvim_get_hl(0, {})
for name, spec in pairs(theme) do
	if spec.link then theme[name] = vim.api.nvim_get_hl(0, { name = name, link = false }) end
end
io.write(vim.json.encode(theme))
