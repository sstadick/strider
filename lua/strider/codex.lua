local state = require("strider.state")
local ui = require("strider.ui")
local messages = require("strider.rpc.messages")
local threads = require("strider.codex.threads")
local turns = require("strider.codex.turns")

local M = { turn_scoped_permissions = true, local_images = true }
M.__index = M

function M.command(config)
	return vim.list_extend(vim.deepcopy(config.codex_cmd), { "app-server", "--listen", "stdio://" })
end

function M.new(session)
	return setmetatable({ session = session, lane = session.lane, job_id = session.job_id, serial = 0, callbacks = {}, queue = {} }, M)
end

function M:write(packet)
	if self.dead or self.session.job_id ~= self.job_id then return false end
	local ok, bytes = pcall(vim.fn.chansend, self.job_id, vim.json.encode(packet) .. "\n")
	return ok and bytes > 0
end

function M:request(method, params, cb)
	self.serial = self.serial + 1
	self.callbacks[self.serial] = cb
	if next(params) == nil then params = vim.empty_dict() end
	if not self:write({ id = self.serial, method = method, params = params }) then
		self.callbacks[self.serial] = nil
		cb(nil, "Could not send " .. method .. " to Codex")
	end
end

function M:receive(packet)
	if self.dead then return end
	if packet.id ~= nil and packet.method then
		require("strider.codex.requests").answer(self, packet)
	elseif packet.id ~= nil then
		local cb = self.callbacks[packet.id]
		self.callbacks[packet.id] = nil
		if cb then cb(packet.result, packet.error and packet.error.message) end
	elseif packet.params and packet.params.threadId == self.thread and self.thread then
		turns.event(self, packet.method, packet.params)
	end
end

function M:initialize()
	self:request("initialize", { clientInfo = { name = "strider", version = "0.1.0" } }, function(_, err)
		if err then return self:fail_start(err) end
		self:write({ method = "initialized" })
		local id = self.lane == "main" and require("strider.chat_session").backend_id(self.session, "codex", vim.env.CODEX_HOME)
		local switch = self.session.switching
		local importing = switch and switch.parked
		if importing then id = nil end
		threads.open(self, id or nil, "startup", function(open_err)
			if open_err then return self:fail_start(open_err) end
			local queue = self.queue
			self.queue = nil
			for _, run in ipairs(queue) do run() end
			if importing then switch.finish() end
		end)
	end)
end

function M:export_chat(done)
	local function read(start_err)
		if start_err then return done(nil, start_err) end
		require("strider.codex.history").read(self, function(turns, err)
			if err then return done(nil, err) end
			local messages = vim.list_slice(self.prefix or {})
			vim.list_extend(messages, require("strider.handoff").from_codex(turns))
			done(messages)
		end)
	end
	if self.queue then table.insert(self.queue, read) else read() end
end

function M:fail_start(reason)
	local switch = self.session.switching
	if switch and switch.parked then return switch.finish(reason) end
	self:closed(reason)
	if self.session.job_id then vim.fn.jobstop(self.session.job_id) end
end

function M:closed(reason)
	if self.dead then return end
	self.dead = true
	local detail = reason or "Codex app-server disconnected"
	local pending = state.peek_pending_request(self.lane)
	if pending and pending.operation ~= "command" then
		turns.finish(self, { status = "failed", error = { message = detail } })
	elseif reason or pending then
		messages.handle_extension_error({ error = detail }, self.lane)
	end
	local callbacks = self.callbacks
	self.callbacks = {}
	for _, cb in pairs(callbacks) do cb(nil, detail) end
	for _, run in ipairs(self.queue or {}) do run(detail) end
	self.queue = nil
end

local function route(self, kind, data, done)
	local text = data.message or ""
	local name, arg = text:match("^/([%w_%-]+)%s*(.*)$")
	if kind == "prompt" then
		if data.images or not name or turns.operations[name] then
			return turns.start(self, name, arg or text, data.images, done)
		end
		return threads.command(self, name, arg, done)
	elseif kind == "new_session" then
		return threads.open(self, nil, "new", done)
	elseif kind == "get_fork_messages" then
		return threads.fork_points(self, done)
	elseif kind == "fork" then
		return threads.open(self, self.thread, "fork", done, data.entryId)
	elseif kind == "compact" and not data.customInstructions then
		self.starting, self.compact_done, self.tools = true, done, {}
		return self:request("thread/compact/start", { threadId = self.thread }, function(_, err)
			if err then self.starting, self.compact_done = nil, nil; done(err) end
		end)
	end
	done("Codex does not support this Strider command: " .. kind)
end

function M:send(kind, data, callback)
	if self.dead then return false end
	local pending = state.peek_pending_request(self.lane)
	local function done(err, result)
		local event = { success = err == nil, error = err, command = kind, data = result }
		if callback then callback(event, self.lane)
		elseif pending and pending == state.peek_pending_request(self.lane) then
			if err and pending.operation ~= "command" then
				turns.finish(self, { status = "failed", error = { message = err } })
			elseif err or pending.operation == "command" then messages.handle_response(event, self.lane) end
		elseif err then ui.notify(err, vim.log.levels.WARN) end
	end
	local function run(err)
		if err then done(err) else route(self, kind, data, done) end
	end
	if self.queue then table.insert(self.queue, run) else run() end
	return true
end

local function send_control(self, method, params)
	self:request(method, params, function(_, err)
		if err then ui.notify("Codex: " .. err, vim.log.levels.WARN) end
	end)
end

function M:steer(text, images)
	if not self.turn or self.compact_done then
		ui.notify("Codex is starting the turn. Send again when it is running.", vim.log.levels.INFO)
		return false
	end
	send_control(self, "turn/steer", { threadId = self.thread, expectedTurnId = self.turn,
		input = turns.input(text, images) })
	return true
end

function M:interrupt()
	if self.dead then return false end
	local pending = state.peek_pending_request(self.lane)
	if not self.turn and not self.starting and (not pending or pending.operation == "command") then return false end
	if self.turn then send_control(self, "turn/interrupt", { threadId = self.thread, turnId = self.turn })
	else self.stop_requested = true end
	return true
end

return M
