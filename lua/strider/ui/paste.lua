local M = {}
local root = vim.fs.joinpath(vim.uv.os_homedir(), ".cache", "strider", "pastes")

local function read_asset(id, name, label, path_only)
	if #id ~= 32 or not id:match("^%x+$") then error("Invalid Strider paste ID", 0) end
	local path = vim.fs.joinpath(root, id, name)
	local file = io.open(path, "rb")
	if not file then error((label or "Clipboard transfer") .. " is missing. Paste the capture again.", 0) end
	local data = not path_only and file:read("*a")
	file:close()
	return data, path
end

-- Rex pastes only the receipt. Expand it in the composer, even if a bracketed
-- paste arrived in chunks, and leave any text on either side in place.
function M.expand(buf)
	if vim.api.nvim_get_current_buf() ~= buf then return end
	local cursor = vim.api.nvim_win_get_cursor(0)
	local line = vim.api.nvim_get_current_line()
	local first, last, id = line:find("strider%-paste:(%x+)")
	if not first or #id < 32 then return end
	id, last = id:sub(1, 32), first + #"strider-paste:" + 31
	local ok, draft = pcall(read_asset, id, "draft.txt")
	if not ok then return end
	local lines = vim.split(draft, "\n", { plain = true })
	vim.api.nvim_buf_set_text(buf, cursor[1] - 1, first - 1, cursor[1] - 1, last, lines)
	if cursor[2] >= first - 1 then
		local col = #lines[#lines] + math.max(0, cursor[2] - last)
		if #lines == 1 then col = col + first - 1 end
		vim.api.nvim_win_set_cursor(0, { cursor[1] + #lines - 1, col })
	end
end

-- Read only explicitly marked attachments from the private transfer cache.
function M.attachments(text, local_images)
	local images = {}
	local function replace(label, id, index)
		local data, path = read_asset(id, index .. ".png", label, local_images)
		if local_images then images[#images + 1] = { path = path }
		else images[#images + 1] = { type = "image", mimeType = "image/png", data = vim.base64.encode(data) } end
		return ("[%s — image %d] %s"):format(label, #images, path)
	end
	local message = text:gsub("!%[([^%]\n]*)%]%(strider%-image:(%x+)/(%d+)%)", replace)
	if message:find("](strider-image:", 1, true) then error("Incomplete Strider image reference", 0) end
	return message, images
end

return M
