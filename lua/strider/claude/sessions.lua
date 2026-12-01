local history = require("strider.claude.history")
local bookmarks = require("strider.chat_session")
local protocol = require("strider.claude.protocol")
local store = require("strider.backend_store")
local handoff = require("strider.handoff")
local state = require("strider.state")
local ui = require("strider.ui")
local M = {}

local function exists(cwd, id)
	local path = history.path(cwd, id)
	return path and vim.uv.fs_stat(path) ~= nil
end

function M.arguments(cmd, id, resume, model, effort)
	table.insert(cmd, (resume and "--resume=" or "--session-id=") .. id)
	if model then vim.list_extend(cmd, { "--model", model }) end
	if effort then vim.list_extend(cmd, { "--effort", effort }) end
	return cmd
end

function M.prepare(session, cmd)
	local chosen = require("strider.agent.lanes").profile(session, state.get_config().claude_models)
	local id
	if session.lane == "main" then
		id = bookmarks.backend_id(session, "claude", vim.env.CLAUDE_CONFIG_DIR)
		if session.switching then id = nil end
		if
			id
			and not exists(session.cwd, id)
			and not store.read("claude-handoffs", id)
			and not store.read("claude-notes", id)
		then
			ui.notify("Previous Claude session unavailable. Opening a new chat.", vim.log.levels.WARN)
			id = nil
		end
	end
	session.claude_id, session.claude_model, session.claude_effort =
		id or protocol.uuid(), chosen.model, chosen.reasoning or chosen.effort
	M.arguments(
		cmd,
		session.claude_id,
		id ~= nil and exists(session.cwd, id),
		session.claude_model,
		session.claude_effort
	)
end

function M.widget(c)
	state.set_widget({ "Claude · " .. (c.model or "default") .. (c.effort and " (" .. c.effort .. ")" or "") }, c.lane)
	ui.refresh_compose_winbar(c.lane)
end

function M.ready(c)
	local sw = c.session.switching
	if sw and sw.parked then
		c.prefix = sw.messages
		store.write("claude-handoffs", c.thread, c.prefix)
	elseif c.lane == "main" then
		c.prefix = store.read("claude-handoffs", c.thread)
	end
	c.handoff_sent = false
	for _, row in ipairs(history.rows(c.session.cwd, c.thread)) do
		local content = row.message.content
		if type(content) == "table" and content[1] and content[1].text == history.context_start then
			c.handoff_sent = true
		end
	end
	if c.lane == "main" then
		local blocks = vim.list_extend(handoff.blocks(c.prefix), history.blocks(c.session.cwd, c.thread))
		c.sent_notes = {}
		vim.list_extend(blocks, handoff.blocks(require("strider.claude.notes").pending(c)))
		local snapshot = { blocks = blocks, reason = c.open_reason or "startup" }
		if sw and sw.parked then
			sw.snapshot = snapshot
			sw.finish()
		else
			bookmarks.remember(c.session, c.thread)
			ui.restore_chat_history(c.session, snapshot)
		end
	end
	M.widget(c)
end

function M.open(c, id, reason, done, schema)
	if c.busy then return done("Stop the current Claude turn before changing sessions") end
	local resume = id ~= nil and exists(c.session.cwd, id)
	if id and not resume and reason ~= "configuration" then
		return done("Claude session not found in this project: " .. id)
	end
	local next_id = id or protocol.uuid()
	local cmd = require("strider.claude").command(state.get_config(), c.lane, schema)
	M.arguments(cmd, next_id, resume, c.model, c.effort)
	local context = c.lane ~= "main" and reason == "configuration" and M.export(c) or nil
	if not require("strider.rpc").replace_worker(c.session, cmd) then return done("Could not restart Claude Code") end
	c.thread, c.job_id, c.open_reason = next_id, c.session.job_id, reason
	c.schema = schema == true
	c.startup, c.tools, c.tasks, c.queue = {}, {}, {}, {}
	c.generation = c.generation + 1
	if c.lane ~= "main" then c.prefix = context end
	c.memory = {}
	c:initialize(done)
end

function M.reconfigure(c, done, schema)
	local id = c.lane == "main" and c.thread or nil
	M.open(c, id, "configuration", done, schema)
end

function M.export(c)
	local rows = vim.deepcopy(c.prefix or {})
	vim.list_extend(rows, c.lane == "main" and history.export(c.session.cwd, c.thread) or history.export_rows(c.memory))
	if c.lane == "main" then vim.list_extend(rows, require("strider.claude.notes").pending(c)) end
	return rows
end

function M.pick(c, target, done)
	local rows = history.list(c.session.cwd)
	if target ~= "" then
		local matches = vim.tbl_filter(
			function(r) return vim.startswith(r.id, target) or history.path(c.session.cwd, r.id) == target end,
			rows
		)
		if #matches ~= 1 then return done("Expected one Claude session in this project, got " .. #matches) end
		return M.open(c, matches[1].id, "resume", done)
	end
	for _, row in ipairs(rows) do
		local blocks = history.blocks(c.session.cwd, row.id)
		row.label = row.id
		for _, b in ipairs(blocks) do
			if b.role == "user" then
				row.label = b.text:gsub("%s+", " "):sub(1, 90) .. " · " .. row.id
				break
			end
		end
	end
	vim.ui.select(
		rows,
		{ prompt = "Claude sessions for this project", format_item = function(r) return r.label end },
		function(row)
			if c.dead then return end
			if row then
				M.open(c, row.id, "resume", done)
			else
				done()
			end
		end
	)
end

return M
