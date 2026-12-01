local state = require("strider.state")
local messages = require("strider.rpc.messages")
local sessions = require("strider.claude.sessions")
local protocol = require("strider.claude.protocol")
local events = require("strider.claude.events")
local M = { turn_scoped_permissions = true }
M.__index = M

function M.command(config, lane, schema)
	local cmd = vim.deepcopy(config.claude_cmd)
	vim.list_extend(cmd, {
		"--print",
		"--input-format",
		"stream-json",
		"--output-format",
		"stream-json",
		"--verbose",
		"--include-partial-messages",
		"--permission-prompt-tool",
		"stdio",
		"--permission-mode",
		"plan",
	})
	if lane and lane ~= "main" then table.insert(cmd, "--no-session-persistence") end
	if schema then
		vim.list_extend(cmd, { "--json-schema", vim.json.encode(require("strider.agent.review").schema) })
	end
	return cmd
end

function M.prepare(session, cmd) sessions.prepare(session, cmd) end

function M.new(session)
	return setmetatable({
		session = session,
		lane = session.lane,
		job_id = session.job_id,
		thread = session.claude_id,
		serial = 0,
		callbacks = {},
		startup = {},
		queue = {},
		tools = {},
		tasks = {},
		generation = 0,
		memory = {},
		permissions = {},
		model = session.claude_model,
		model_choice = session.claude_model or "default",
		effort = session.claude_effort,
	}, M)
end

function M:write(packet)
	if self.dead or self.session.job_id ~= self.job_id then return false end
	local ok, bytes = pcall(vim.fn.chansend, self.job_id, vim.json.encode(packet) .. "\n")
	return ok and bytes > 0
end

function M:request(request, cb)
	self.serial = self.serial + 1
	local id = "strider-" .. self.serial
	local timer
	local function done(result, err)
		if not self.callbacks[id] then return end
		self.callbacks[id] = nil
		if timer and not timer:is_closing() then
			timer:stop()
			timer:close()
		end
		if self.dead and not self.closing then return end
		cb(result, err)
	end
	self.callbacks[id] = done
	timer = vim.defer_fn(function() done(nil, "Claude control request timed out: " .. request.subtype) end, 30000)
	if not self:write({ type = "control_request", request_id = id, request = request }) then
		done(nil, "Could not send " .. request.subtype .. " to Claude")
	end
end

function M:receive(packet)
	if self.dead then return end
	if packet.type == "control_response" then
		local response = packet.response or {}
		local cb = self.callbacks[response.request_id]
		if cb then
			cb(response.response, response.subtype == "error" and (response.error or "Claude request failed") or nil)
		end
	elseif packet.type == "control_request" then
		protocol.answer(self, packet)
	elseif packet.type == "control_cancel_request" then
		protocol.cancel(self, packet.request_id)
	elseif not packet.parent_tool_use_id then
		events.receive(self, packet)
	end
end

function M:initialize(done)
	self:request({
		subtype = "initialize",
		hooks = { PreToolUse = {
			{ matcher = ".*", hookCallbackIds = { "strider_permissions" } },
		} },
	}, function(info, err)
		if err then
			if done then done(err) end
			return self:fail_start(err)
		end
		self.models = (info or {}).models or {}
		local ok, why = pcall(sessions.ready, self)
		if not ok then
			if done then done(why) end
			return self:fail_start(why)
		end
		local queued = self.startup or {}
		self.startup = nil
		if done then done() end
		for _, run in ipairs(queued) do
			run()
		end
	end)
end

function M:fail_start(reason)
	local sw = self.session.switching
	if sw and sw.parked then return sw.finish(reason) end
	self:closed(reason)
	if self.session.job_id then vim.fn.jobstop(self.session.job_id) end
end

function M:closed(reason)
	if self.dead then return end
	self.dead, self.closing = true, true
	protocol.cancel_all(self)
	local err = reason or "Claude Code disconnected"
	if self.busy then
		events.finish(self, { is_error = true, result = err })
	elseif reason then
		messages.handle_extension_error({ error = err }, self.lane)
	end
	local callbacks = vim.tbl_values(self.callbacks)
	for _, cb in ipairs(callbacks) do
		cb(nil, err)
	end
	for _, run in ipairs(self.startup or {}) do
		run(err)
	end
	self.startup = nil
	self.closing = nil
end

function M:send(kind, data, callback)
	if self.dead then return false end
	local pending = state.peek_pending_request(self.lane)
	local function done(err, result)
		local event = { success = err == nil, error = err, command = kind, data = result }
		if callback then
			callback(event, self.lane)
		elseif pending == state.peek_pending_request(self.lane) then
			messages.handle_response(event, self.lane)
		elseif err then
			require("strider.ui").notify(err, vim.log.levels.WARN)
		end
	end
	local function run(err)
		if err then return done(err) end
		require("strider.claude.commands").route(self, kind, data, done)
	end
	if self.startup then
		table.insert(self.startup, run)
	else
		run()
	end
	return true
end

function M:export_chat(done)
	local function read(err)
		if err then return done(nil, err) end
		local ok, rows = pcall(sessions.export, self)
		done(ok and rows or nil, not ok and rows or nil)
	end
	if self.startup then
		table.insert(self.startup, read)
	else
		read()
	end
end

function M:next_input()
	local input = table.remove(self.queue, 1)
	return require("strider.claude.turns").input(self, input.text, input.images)
end

function M:steer(text, images)
	if not self.busy or self.aborted or self.compact_done then return false end
	-- Claude streaming input queues another turn; it does not replace the
	-- current prompt. Keep Strider busy until the queued turns settle too.
	table.insert(self.queue, { text = text, images = images })
	return true
end

function M:interrupt()
	if not self.busy and not self.startup then return false end
	self.aborted, self.queue = true, {}
	protocol.cancel_all(self)
	if self.startup then
		self.stop_requested = true
		return true
	end
	self:request({ subtype = "interrupt" }, function(_, err)
		if err then events.finish(self, { is_error = true, result = err }) end
	end)
	return true
end

return M
