if vim.g.loaded_strider == 1 then
	return
end

vim.g.loaded_strider = 1

vim.api.nvim_create_user_command("StriderChat", function(opts)
	require("strider").chat(opts.args, opts)
end, {
	nargs = "*",
	range = true,
	desc = "Toggle Strider chat; with args or a range, open compose prefilled with context",
})

vim.api.nvim_create_user_command("StriderBackend", function(opts)
	require("strider.backend_switch").select(opts.args)
end, {
	nargs = "?",
	complete = function(lead)
		return vim.tbl_filter(function(name) return vim.startswith(name, lead) end, require("strider.backends").names())
	end,
	desc = "Choose the backend for Strider chat and new work",
})

vim.api.nvim_create_user_command("StriderChatTheme", function(opts)
	local name = opts.args
	local theme = name ~= "off" and name
	require("strider").setup({ chat_theme = theme })
end, {
	nargs = 1,
	complete = function(lead)
		local choices = vim.fn.getcompletion(lead, "color")
		for _, name in ipairs({ "codex", "off" }) do
			if vim.startswith(name, lead) and not vim.tbl_contains(choices, name) then table.insert(choices, name) end
		end
		return choices
	end,
	desc = "Set the main chat colorscheme or use off to follow the editor",
})

vim.api.nvim_create_user_command("StriderChatReadOnly", function(opts)
	require("strider").chat_read_only(opts.args)
end, {
	nargs = "?",
	complete = function()
		return { "on", "off", "toggle" }
	end,
	desc = "Toggle read-only instructions and edit/write blocking for Strider chat prompts",
})

vim.api.nvim_create_user_command("StriderSearch", function(opts)
	require("strider").search(opts.args)
end, { nargs = "*", desc = "Run Strider search or open recent searches" })

vim.api.nvim_create_user_command("StriderReview", function(opts)
	require("strider").review(opts.args, opts)
end, { nargs = "*", range = true, desc = "Open the Strider review editor on the dedicated review lane" })

vim.api.nvim_create_user_command("StriderPatch", function(opts)
	require("strider").patch(opts.args, opts)
end, { nargs = "*", range = true, desc = "Open the Strider patch editor for a selection or active review item" })

vim.api.nvim_create_user_command("StriderPatches", function()
	require("strider").patches()
end, { desc = "Pick a Strider patch summary" })

vim.api.nvim_create_user_command("StriderPatchLatest", function()
	require("strider").patch_latest()
end, { desc = "Open the latest Strider patch summary" })

vim.api.nvim_create_user_command("StriderComment", function(opts)
	require("strider").comment(opts.args, opts)
end, { nargs = "*", range = true, desc = "Leave a Strider review comment on the current item or visual selection" })

vim.api.nvim_create_user_command("StriderComments", function()
	require("strider").comments()
end, { desc = "Open Strider review comments" })

vim.api.nvim_create_user_command("StriderReviewItems", function()
	require("strider").review_items()
end, { desc = "Open Strider review items" })

vim.api.nvim_create_user_command("StriderReviewSummary", function()
	require("strider").review_summary()
end, { desc = "Edit and forward the completed Strider review summary" })

vim.api.nvim_create_user_command("StriderNext", function(opts)
	require("strider").next_step(opts.bang)
end, { bang = true, desc = "Advance to the next Strider review item; ! accepts the current stop first" })

vim.api.nvim_create_user_command("StriderPrev", function()
	require("strider").prev_step()
end, { desc = "Move to the previous Strider review item" })

vim.api.nvim_create_user_command("StriderSearches", function()
	require("strider").searches()
end, { desc = "Open recent Strider flow searches" })

vim.api.nvim_create_user_command("StriderLogFlow", function()
	require("strider").flow_log()
end, { desc = "Toggle the Strider search/flow log" })

vim.api.nvim_create_user_command("StriderLogQ", function()
	require("strider").q_log()
end, { desc = "Toggle the StriderQ log" })

vim.api.nvim_create_user_command("StriderLogPatch", function()
	require("strider").patch_log()
end, { desc = "Toggle the Strider patch log" })

vim.api.nvim_create_user_command("StriderLogReview", function()
	require("strider").review_log()
end, { desc = "Toggle the Strider review log" })

vim.api.nvim_create_user_command("StriderQ", function(opts)
	require("strider").q(opts.args, opts)
end, {
	bang = true,
	nargs = "*",
	range = true,
	desc = "Open the StriderQ editor; use --fast/--deep to choose the model",
})

vim.api.nvim_create_user_command("StriderCards", function()
	require("strider").cards()
end, { desc = "Pick a Strider surface" })

vim.api.nvim_create_user_command("StriderQs", function()
	require("strider").q_cards()
end, { desc = "Pick a StriderQ answer" })

vim.api.nvim_create_user_command("StriderQLatest", function()
	require("strider").q_latest()
end, { desc = "Open the latest StriderQ answer" })

vim.api.nvim_create_user_command("StriderCardsClear", function(opts)
	require("strider").cards_clear(opts)
end, { bang = true, desc = "Dismiss completed Strider surfaces; ! includes running surfaces" })

vim.api.nvim_create_user_command("StriderRetry", function()
	require("strider").retry()
end, { desc = "Re-dispatch the Strider plan turn if it stalled" })

vim.api.nvim_create_user_command("StriderStop", function()
	require("strider").stop()
end, { desc = "Abort the current main-lane Strider turn" })

vim.api.nvim_create_user_command("StriderStopFlow", function()
	require("strider").stop_flow()
end, { desc = "Abort the current flow-lane Strider turn" })

vim.api.nvim_create_user_command("StriderBack", function()
	require("strider.ui.chat_links").back()
end, { desc = "Return to the chat location that opened a file" })

vim.api.nvim_create_user_command("StriderTranscript", function()
	require("strider").transcript()
end, { desc = "Open the active chat transcript in a scratch split" })

vim.api.nvim_create_user_command("StriderSessions", function()
	require("strider").sessions()
end, { desc = "Browse saved sessions on the selected Strider backend" })

vim.api.nvim_create_user_command("StriderResume", function(opts)
	require("strider").resume(opts.args)
end, { nargs = "*", complete = "file", desc = "Resume a saved session by id or path on the selected backend" })

vim.api.nvim_create_user_command("StriderStatus", function()
	require("strider").status()
end, { desc = "Open the Strider status surface" })

vim.api.nvim_create_autocmd("VimLeavePre", {
	callback = function()
		if package.loaded["strider.rex"] then require("strider.rex").clear() end
		local state = package.loaded["strider.state"]
		if state then
			require("strider.chat_session").release(state.get_session("main"))
		end
	end,
})
