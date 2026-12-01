local backends = require("strider.backends")
local bookmarks = require("strider.chat_session")
local handoff = require("strider.handoff")
local rpc = require("strider.rpc")
local state = require("strider.state")
local ui = require("strider.ui")
local M = {}

-- Keep the source worker and its native bookmark alive until the destination
-- acknowledges its import. Job generation checks discard stale notifications.
local fields = { "job_id", "last_job_id", "adapter", "backend", "bookmark_dir", "response_callbacks",
	"widget", "status", "stdout_tail", "stderr_tail", "last_error", "detail_token", "detail_callback" }

local function detach(session)
	local old = {}
	for _, key in ipairs(fields) do old[key], session[key] = session[key], nil end
	session.last_job_id, session.response_callbacks, session.widget, session.status = false, {}, {}, {}
	return old
end

local function retire(worker)
	if worker.adapter then worker.adapter.dead = true end
	if worker.job_id then pcall(vim.fn.jobstop, worker.job_id) end
	bookmarks.release(worker)
end

local function finish(session, transfer, err)
	if session.switching ~= transfer then return end
	if transfer.timer and not transfer.timer:is_closing() then
		transfer.timer:stop()
		transfer.timer:close()
	end
	if not err and not transfer.snapshot then err = "The new backend did not return its chat history" end
	if not err then
		local saved, why = pcall(backends.remember, session.cwd, transfer.target)
		if not saved then err = why end
	end
	session.switching = nil
	if err then
		if transfer.parked then
			retire(detach(session))
			for _, key in ipairs(fields) do session[key] = transfer.parked[key] end
		end
		ui.notify("Could not switch to " .. backends.label(transfer.target) .. ": " .. tostring(err), vim.log.levels.ERROR)
	else
		retire(transfer.parked)
		bookmarks.remember(session, transfer.snapshot.file or session.adapter and session.adapter.thread)
		ui.restore_chat_history(session, { blocks = transfer.snapshot.blocks, reason = "backend" })
		ui.notify("Chat continued on " .. backends.label(transfer.target), vim.log.levels.INFO)
	end
	ui.refresh_log_winbar("main")
	ui.refresh_compose_winbar("main")
	ui.refresh_compose_hint()
end

local function import_pi(session, transfer, messages)
	rpc.send_command("get_commands", {}, "main", function(reply)
		if session.switching ~= transfer then return end
		for _, cmd in ipairs(reply.data and reply.data.commands or {}) do
			if cmd.name == "strider_handoff" and cmd.source == "extension" then
				local sent = rpc.send_extension_command("main", "/strider_handoff " .. vim.json.encode(messages), function(e)
					if not e.success then transfer.finish(e.error or "Pi could not import the conversation") end
				end)
				if not sent then transfer.finish("Could not send history to Pi") end
				return
			end
		end
		transfer.finish(reply.error or "Pi did not load the Strider chat import command")
	end)
end

local function import(session, transfer, messages)
	if session.switching ~= transfer then return end
	transfer.messages, transfer.parked = messages, detach(session)
	if not rpc.start("main", session.cwd, transfer.target) then return transfer.finish("Could not launch the backend") end
	if transfer.target == "pi" then import_pi(session, transfer, messages) end
end

local function export(session, transfer)
	if session.adapter then
		session.adapter:export_chat(function(messages, err)
			if err then transfer.finish(err) else import(session, transfer, messages) end
		end)
	else
		rpc.send_command("get_messages", {}, "main", function(e)
			if not e.success or not (e.data and e.data.messages) then return transfer.finish(e.error or "Pi could not read the chat") end
			import(session, transfer, handoff.from_pi(e.data.messages))
		end)
	end
end

local function switch(target)
	local cwd = vim.fn.getcwd()
	local session = state.get_session("main")
	if session and session.switching then
		ui.notify("A backend switch is already in progress", vim.log.levels.WARN)
		return false
	end
	if target == backends.current(cwd) then return true end
	local cmd = rpc.command_list("main", target)
	if vim.fn.executable(cmd[1]) ~= 1 then
		ui.notify("Backend executable unavailable: " .. cmd[1], vim.log.levels.ERROR)
		return false
	end
	if not session or session.cwd ~= cwd or not session.backend then
		backends.remember(cwd, target)
		ui.notify("Strider backend set to " .. backends.label(target))
		return true
	end
	if session.pending_request or session.pending_clarify then
		ui.notify("Wait for the current chat turn or stop it with :StriderStop before switching", vim.log.levels.WARN)
		return false
	end
	if not session.job_id and not rpc.start("main", cwd) then return false end
	local transfer = { target = target }
	session.switching = transfer
	transfer.finish = function(err) finish(session, transfer, err) end
	ui.refresh_compose_winbar("main")
	transfer.timer = vim.defer_fn(function()
		transfer.finish("Timed out preparing the new conversation")
	end, 30000)
	export(session, transfer)
	return true
end

function M.select(arg)
	arg = vim.trim(arg or ""):lower()
	if arg ~= "" then
		if backends.supports(arg) then return switch(arg) end
		ui.notify("Available Strider backends: " .. table.concat(backends.names(), ", "), vim.log.levels.WARN)
		return false
	end
	local choices, current = {}, backends.current()
	for _, name in ipairs(backends.names()) do
		table.insert(choices, { name = name, label = backends.label(name) .. (name == current and " (current)" or "") })
	end
	return require("strider.picker").select("Strider backend", choices, function(item) switch(item.name) end)
end

return M
