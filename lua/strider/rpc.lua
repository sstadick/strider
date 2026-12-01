local backends = require("strider.backends")
local chat_session = require("strider.chat_session")
local extension_ui = require("strider.rpc.extension_ui")
local messages = require("strider.rpc.messages")
local tool_events = require("strider.rpc.tool_events")
local state = require("strider.state")
local ui = require("strider.ui")

local M = {}

local function normalize_lane(lane)
	return state.normalize_lane(lane)
end

local function resolve_lane_and_cwd(arg1, arg2)
	if state.is_lane(arg1) then
		return normalize_lane(arg1), arg2
	end
	return normalize_lane(arg2), arg1
end

local function resolve_lane_and_payload(arg1, arg2)
	if arg2 == nil then
		return "main", arg1
	end
	if state.is_lane(arg1) then
		return normalize_lane(arg1), arg2
	end
	return normalize_lane(arg2), arg1
end

local function append_cli_arg(cmd, flag, value)
	if value == nil then
		return
	end
	value = tostring(value)
	if vim.trim(value) == "" then
		return
	end
	vim.list_extend(cmd, { flag, value })
end

local function append_lane_model_args(cmd, lane)
	local profile = state.resolve_lane_model(lane)
	if not profile then
		return
	end
	append_cli_arg(cmd, "--provider", profile.provider)
	append_cli_arg(cmd, "--model", profile.model)
	append_cli_arg(cmd, "--thinking", profile.thinking or profile.reasoning)
end

function M.command_list(lane, backend)
	local config = state.get_config()
	local driver = backends.driver(backend or backends.current())
	if driver then return driver.command(config, lane) end
	local cmd = vim.deepcopy(config.pi_cmd)
	local extension = config.extension_path or (config.plugin_root .. "/pi/strider-stepper.ts")
	append_lane_model_args(cmd, lane)
	vim.list_extend(cmd, { "--mode", "rpc", "--extension", extension })
	return cmd
end

local function decode(line, adapter)
	local ok, value = pcall(vim.json.decode, line, adapter and { luanil = { object = true } } or {})
	if ok then
		return value
	end
end

-- Send an extension_ui_response back to pi. Payload merges an id + any
-- response-specific fields (value / cancelled / confirmed).
function M.send_ui_response(id, payload, lane)
	local session = state.get_session(lane)
	if not session or not session.job_id then
		return false
	end
	-- pi-coding-agent uses crypto.randomUUID() (strings) as ids. Echo the
	-- id back as-is — do not coerce to/from number.
	local body = vim.tbl_extend("force", { type = "extension_ui_response", id = id }, payload or {})
	local ok, encoded = pcall(vim.json.encode, body)
	if not ok then
		return false
	end
	vim.fn.chansend(session.job_id, encoded .. "\n")
	require("strider.rex").answered(lane, id)
	return true
end

local function dispatch(event, lane)
	if event.type == "response" then
		messages.handle_response(event, lane)
		return
	end
	if event.type == "extension_error" then
		local session = state.get_session(lane)
		local sw = session and session.switching
		if sw and sw.parked then return sw.finish(event.error or "Pi could not import the chat") end
		messages.handle_extension_error(event, lane)
		return
	end
	if event.type == "message_update" then
		messages.handle_message_update(event, lane)
		return
	end
	if event.type == "message_end" then
		messages.handle_message_end(event, lane)
		return
	end
	if event.type == "agent_settled" then
		messages.handle_agent_settled(event, lane)
		return
	end
	if event.type == "tool_execution_start" then
		tool_events.handle_tool_start(event, lane)
		return
	end
	if event.type == "tool_execution_update" and lane == "main" then
		ui.update_chat_tool(event, false)
		return
	end
	if event.type == "tool_execution_end" then
		tool_events.handle_tool_end(event, lane)
		return
	end
	if event.type == "extension_ui_request" then
		local session = state.get_session(lane)
		local job = session.job_id
		extension_ui.handle(event, lane, function(id, payload)
			if state.get_session(lane) == session and session.job_id == job then
				return M.send_ui_response(id, payload, lane)
			end
		end)
	end
end

-- Reusable per-call buffers to reduce GC pressure during rapid streaming.
-- split_lines populates `reuse_lines`; consume_json decodes into
-- `reuse_events`. Both are cleared at the start of each call.
local reuse_lines = {}
local reuse_events = {}

local function split_lines(data, tail)
	if #data == 0 then
		return reuse_lines, tail, 0
	end

	local count = 0
	local current = tail .. (data[1] or "")
	for index = 2, #data do
		count = count + 1
		reuse_lines[count] = current
		current = data[index] or ""
	end
	if data[#data] == "" then
		if current ~= "" then
			count = count + 1
			reuse_lines[count] = current
		end
		return reuse_lines, "", count
	end
	return reuse_lines, current, count
end

local function schedule_for_worker(session, lane, fn)
	local job = session.last_job_id
	vim.schedule(function()
		if state.get_session(lane) == session and session.last_job_id == job then
			fn()
		end
	end)
end

local function consume_json(session, data, tail_key, lane)
	local lines, new_tail, line_count = split_lines(data, session[tail_key])
	session[tail_key] = new_tail
	local event_count = 0
	for i = 1, line_count do
		local event = decode(lines[i], session.adapter)
		if event then
			event_count = event_count + 1
			reuse_events[event_count] = event
		end
	end
	if event_count > 0 then
		local job = session.last_job_id
		-- Snapshot the events for the scheduled callback; clear reuse buffers.
		local snapshot = {}
		for i = 1, event_count do
			snapshot[i] = reuse_events[i]
			reuse_events[i] = nil
		end
		for i = 1, line_count do
			reuse_lines[i] = nil
		end
		schedule_for_worker(session, lane, function()
			for i = 1, #snapshot do
				if session.last_job_id ~= job then return end
				if session.adapter then session.adapter:receive(snapshot[i])
				else dispatch(snapshot[i], lane) end
			end
		end)
	else
		for i = 1, line_count do
			reuse_lines[i] = nil
		end
	end
end

local function consume_text(session, data, tail_key, lane)
	local lines, new_tail, line_count = split_lines(data, session[tail_key])
	session[tail_key] = new_tail
	if line_count == 0 then
		return
	end
	local snapshot = {}
	for i = 1, line_count do
		snapshot[i] = lines[i]
		lines[i] = nil
	end
	schedule_for_worker(session, lane, function()
		for i = 1, #snapshot do
			ui.append({ "[stderr] " .. snapshot[i] }, lane)
		end
	end)
end

local function launch_worker(session, cmd, replacing)
	local lane = session.lane
	local started, job_id = pcall(vim.fn.jobstart, cmd, {
		env = { STRIDER_LANE = lane },
		cwd = session.cwd,
		on_exit = function(id, code)
			vim.schedule(function()
				if session.job_id ~= id then return end
				if session.switching and session.switching.parked then
					return session.switching.finish("The new backend exited during startup (exit " .. code .. ")")
				end
				if session.switching then session.switching.finish("The source backend disconnected") end
				if session.adapter then session.adapter:closed(code ~= 0 and ("Backend disconnected (exit " .. code .. ")") or nil) end
				chat_session.release(session)
				require("strider.rex").close(lane, true)
				session.job_id, session.last_job_id = nil, false
				ui.notify("Strider backend exited", vim.log.levels.WARN)
			end)
		end,
		on_stderr = function(id, data)
			if session.last_job_id == id then
				consume_text(session, data, "stderr_tail", lane)
			end
		end,
		on_stdout = function(id, data)
			if session.last_job_id == id then
				consume_json(session, data, "stdout_tail", lane)
			end
		end,
	})

	if not started or job_id <= 0 then
		if not replacing then chat_session.release(session) end
		ui.notify("Failed to start " .. cmd[1] .. ": " .. tostring(job_id), vim.log.levels.ERROR)
		return false
	end

	session.job_id = job_id
	session.last_job_id = job_id
	session.stdout_tail, session.stderr_tail = "", ""
	return true
end

-- Some CLI backends select/resume a session through startup arguments. Replace
-- just the process; keep the lane, UI and pending command. Old events are fenced
-- by last_job_id, including the exit callback from the retired process.
function M.replace_worker(session, cmd)
	local old_job = session.job_id
	if not launch_worker(session, cmd, true) then return false end
	if old_job then pcall(vim.fn.jobstop, old_job) end
	return true
end

function M.start(arg1, arg2, backend, fresh)
	local lane, cwd = resolve_lane_and_cwd(arg1, arg2)
	local session = state.ensure_session(lane, cwd)
	backend = backend or backends.current(session.cwd)
	if session.job_id and vim.fn.jobwait({ session.job_id }, 0)[1] == -1 then
		-- Q follow-ups and an ongoing walkthrough still belong to their original worker.
		local replace = fresh or lane == "flow" or lane == "patch"
		if session.backend == backend or not replace or session.pending_request then return true end
		M.stop(lane)
	end

	session.adapter = nil
	local cmd = M.command_list(lane, backend)
	local keep_log = session.last_job_id == nil and session.log_buf ~= nil
	local driver = backends.driver(backend)
	if driver and driver.prepare then driver.prepare(session, cmd) end
	if lane == "main" and not driver then
		chat_session.prepare(session, cmd, session.switching ~= nil)
	end
	if not launch_worker(session, cmd) then return false end
	session.backend = backend
	session.adapter = driver and driver.new(session)
	require("strider.rex").open(lane)
	if session.switching then
		if driver then session.adapter:initialize() end
		return true
	end
	if lane == "main" and state.get_config().open_log_on_start then
		ui.open_log({ preserve_focus = true }, lane)
	end
	ui.append({ "[strider] backend started", "" }, lane)
	if lane == "main" and session.log_buf then
		session.history_start = keep_log and 0 or vim.api.nvim_buf_line_count(session.log_buf)
		session.history_pin = not keep_log and session.last_user_message or nil
	end
	if driver then
		session.adapter:initialize()
	end
	return true
end

function M.stop(lane)
	local session = state.get_session(lane)
	if session and session.switching then session.switching.finish("The chat worker was stopped") end
	if not session or not session.job_id then
		return
	end
	if session.adapter then session.adapter:closed() end
	require("strider.rex").close(state.normalize_lane(lane))
	vim.fn.jobstop(session.job_id)
	session.last_job_id = false
	chat_session.release(session)
	session.job_id = nil
end

-- Abort the current in-flight turn. Pi's RPC layer handles the rest:
-- it cancels active work and emits `agent_settled` with `aborted = true`,
-- which clears pending state, even without a final assistant message.
-- No-op when no turn is in flight (still sends the RPC; pi answers
-- with success=true either way, costs nothing).
function M.abort(lane)
	local session = state.get_session(lane)
	if not session or not session.job_id then
		ui.notify("Strider backend is not running", vim.log.levels.WARN)
		return false
	end
	if session.adapter then return session.adapter:interrupt() end
	vim.fn.chansend(session.job_id, vim.json.encode({ type = "abort" }) .. "\n")
	return true
end

local function send_prompt_payload(lane, message, callback, images)
	local session = state.get_session(lane)
	if not session or not session.job_id then
		ui.notify("Strider backend is not running", vim.log.levels.WARN)
		return false
	end

	if session.adapter then return session.adapter:send("prompt", { message = message, images = images }, callback) end
	local req_id = state.next_request_id(lane)
	if callback then
		messages.register_callback(req_id, callback, lane)
	end
	local payload = {
		id = req_id,
		message = message,
		type = "prompt",
		images = images,
	}
	vim.fn.chansend(session.job_id, vim.json.encode(payload) .. "\n")
	return true
end

function M.send_prompt(arg1, arg2, images)
	local lane, message = resolve_lane_and_payload(arg1, arg2)
	return send_prompt_payload(lane, message, nil, images)
end

function M.send_extension_command(arg1, arg2, callback)
	local lane, message = resolve_lane_and_payload(arg1, arg2)
	return send_prompt_payload(lane, message, callback or function() end)
end

function M.set_chat_read_only(enabled, lane)
	lane = normalize_lane(lane)
	local session = state.get_session(lane)
	if not session or not session.job_id then
		return false
	end
	if session.adapter then return true end
	local value = enabled and "on" or "off"
	return M.send_extension_command(lane, "/strider_chat_read_only " .. value, function(event)
		if not event.success then
			ui.notify("Failed to sync Strider chat read-only mode to pi", vim.log.levels.WARN)
		end
	end)
end

-- Steer an already-running turn with additional user input. Pi inserts
-- the steer message mid-stream; the model sees it and adjusts without
-- a new turn being started. No new pending_request is created — the
-- existing one resolves only once pi emits agent_settled.
function M.send_steer(arg1, arg2, images)
	local lane, message = resolve_lane_and_payload(arg1, arg2)
	local session = state.get_session(lane)
	if not session or not session.job_id then
		ui.notify("Strider backend is not running", vim.log.levels.WARN)
		return false
	end

	if session.adapter then return session.adapter:steer(message, images) end
	local payload = {
		id = state.next_request_id(lane),
		message = message,
		type = "steer",
		images = images,
	}
	vim.fn.chansend(session.job_id, vim.json.encode(payload) .. "\n")
	return true
end

-- Send a raw RPC command (not a prompt). Used for session-management
-- commands like new_session, fork, compact that are dedicated RPC
-- message types rather than slash-commands routed through prompt.
function M.send_command(cmd_type, extra, lane, callback)
	lane = normalize_lane(lane)
	local session = state.get_session(lane)
	if not session or not session.job_id then
		ui.notify("Strider backend is not running", vim.log.levels.WARN)
		return false
	end
	if session.adapter then return session.adapter:send(cmd_type, extra or {}, callback) end
	local req_id = state.next_request_id(lane)
	local payload = vim.tbl_extend("force", extra or {}, {
		id = req_id,
		type = cmd_type,
	})
	if callback then
		messages.register_callback(req_id, callback, lane)
	end
	vim.fn.chansend(session.job_id, vim.json.encode(payload) .. "\n")
	return true
end

return M
