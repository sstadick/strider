local M = {}
local sequence = 0

function M.show_text(title, text, diff)
	if diff and diff ~= "" then text = (text or "") .. "\n\n" .. diff end
	local origin = vim.api.nvim_get_current_win()
	local buf = vim.api.nvim_create_buf(false, true)
	vim.b[buf].strider_chat_themed = true
	vim.bo[buf].bufhidden = "wipe"
	vim.bo[buf].swapfile = false
	vim.api.nvim_buf_set_name(buf, "strider://transcript/" .. buf)
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(text ~= "" and text or "(no text output)", "\n", { plain = true }))
	vim.bo[buf].modifiable = false
	vim.cmd("botright split")
	vim.api.nvim_win_set_buf(0, buf)
	vim.wo.winbar = " " .. tostring(title):gsub("[\r\n]", " "):gsub("%%", "%%%%")
	vim.wo.wrap = false
	vim.api.nvim_win_set_cursor(0, { 1, 0 })
	vim.keymap.set("n", "q", function()
		vim.cmd.close()
		if vim.api.nvim_win_is_valid(origin) then vim.api.nvim_set_current_win(origin) end
	end, { buffer = buf, silent = true, desc = "Close transcript" })
end

function M.request(entry_id, call_id, on_diff)
	local rpc = require("strider.rpc")
	local session = require("strider.state").get_session("main")
	sequence = sequence + 1
	local token = sequence
	session.detail_token, session.detail_callback = token, on_diff
	local arg = vim.json.encode({ token = token, entryId = entry_id, callId = call_id, diffOnly = on_diff and true or nil })
	local sent = rpc.send_command("prompt", { message = "/strider_transcript " .. arg }, "main", function(event)
		if not event.success and session.detail_token == token then
			session.detail_token, session.detail_callback = nil, nil
			vim.notify(event.error or "Unable to open transcript", vim.log.levels.WARN)
		end
	end)
	if not sent then session.detail_token, session.detail_callback = nil, nil end
end

return M
