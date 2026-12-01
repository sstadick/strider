local history = require("strider.codex.history")
local bookmarks = require("strider.chat_session")
local state = require("strider.state")
local ui = require("strider.ui")
local handoff = require("strider.handoff")
local store = require("strider.backend_store")
local M = {}

local function widget(c)
	state.set_widget({ "Codex · " .. c.model .. (c.effort and " (" .. c.effort .. ")" or "") }, c.lane)
	ui.refresh_compose_winbar(c.lane)
end

local function ready(c, reason, blocks, done)
	if c.lane == "main" then
		local snapshot = { blocks = vim.list_extend(handoff.blocks(c.prefix), blocks), reason = reason }
		local sw = c.session.switching
		if sw and sw.parked then sw.snapshot = snapshot
		else
			bookmarks.remember(c.session, c.thread)
			ui.restore_chat_history(c.session, snapshot)
		end
	end
	widget(c)
	done()
end

local function open_prefix(c, thread, reason, id, done)
	local sw = c.session.switching
	local importing = sw and sw.parked
	local prefix = importing and sw.messages or reason == "fork" and c.prefix
	if not prefix or #prefix == 0 then
		if not id or reason == "fork" then return done(nil) end
		local ok, saved = pcall(store.read, "codex-handoffs", thread)
		if not ok then return done(nil, saved) end
		return done(saved)
	end
	local function save(_, err)
		if err then return done(nil, err) end
		local ok, why = pcall(store.write, "codex-handoffs", thread, prefix)
		if not ok then return done(nil, why) end
		done(prefix)
	end
	if importing then return c:request("thread/inject_items", { threadId = thread, items = handoff.codex_items(prefix) }, save) end
	save()
end

function M.open(c, id, reason, done, last_turn)
	local lanes = require("strider.agent.lanes")
	local chosen = lanes.profile(c.session, state.get_config().codex_models)
	local params = { cwd = c.session.cwd, threadId = id, model = chosen.model, approvalPolicy = "never",
		sandbox = lanes.read_only(c.session) and "read-only" or "danger-full-access" }
	if not id and c.lane ~= "main" then params.ephemeral = true end
	local method = id and "thread/resume" or "thread/start"
	if reason == "fork" then method, params.lastTurnId = "thread/fork", last_turn end
	c:request(method, params, function(res, err)
		if err then
			if id and reason == "startup" and (err:match("not found") or err:match("no rollout")) then
				ui.notify("Previous Codex thread unavailable. Opening a new chat.", vim.log.levels.WARN)
				return M.open(c, nil, reason, done)
			end
			return done(err)
		end
		local function loaded(blocks, history_err)
			if history_err then return done(history_err) end
			open_prefix(c, res.thread.id, reason, id, function(prefix, prefix_err)
				if prefix_err then return done(prefix_err) end
				c.thread, c.prefix, c.model = res.thread.id, prefix, res.model
				c.effort = chosen.reasoning or res.reasoningEffort
				c.paginated = res.thread.historyMode == "paginated"
				ready(c, reason, blocks, done)
			end)
		end
		if id then history.load(c, res.thread, loaded) else loaded({}) end
	end)
end

local function sessions(c, target, done)
	local params = { cwd = c.session.cwd, sourceKinds = { "appServer", "cli", "vscode", "exec" } }
	history.pages(c, "thread/list", params, function(rows, err)
		if err then return done(err) end
		if target ~= "" then
			local matches = vim.tbl_filter(function(t) return vim.startswith(t.id, target) or t.path == target end, rows)
			if #matches ~= 1 then return done("Expected one matching Codex thread in this project, got " .. #matches) end
			return M.open(c, matches[1].id, "resume", done)
		end
		vim.ui.select(rows, { prompt = "Codex threads for this project", format_item = function(t)
			return (t.name or t.preview or ""):gsub("%s+", " "):sub(1, 90) .. " · " .. t.id
		end }, function(t)
			if c.dead then return end
			if t then M.open(c, t.id, "resume", done) else done() end
		end)
	end)
end

local function transcript(c, arg, done)
	local valid, query = pcall(vim.json.decode, arg)
	if not valid or type(query) ~= "table" or not query.token then return done("Invalid transcript request") end
	history.read(c, function(turns, err)
		if err then return done(err) end
		local text = history.detail(vim.list_extend(handoff.blocks(c.prefix), history.blocks(turns)), query)
		local s = c.session
		if s.detail_token == query.token then
			local cb = s.detail_callback
			s.detail_token, s.detail_callback = nil, nil
			if cb then cb(text or "")
			else require("strider.ui.transcript").show_text("Codex transcript", text or "(no retained output)") end
		end
		done()
	end)
end

local function models(c, name, arg, done)
	history.pages(c, "model/list", {}, function(rows, err)
		if err then return done(err) end
		if name == "thinking" then
			for _, model in ipairs(rows) do
				if model.id == c.model or model.model == c.model then
					local levels = vim.tbl_map(function(v) return v.reasoningEffort end, model.supportedReasoningEfforts)
					local i = vim.fn.index(levels, c.effort or "")
					local chosen = arg ~= "" and arg or levels[(i + 1) % math.max(#levels, 1) + 1]
					if not chosen or not vim.tbl_contains(levels, chosen) then return done("Supported reasoning: " .. table.concat(levels, ", ")) end
					c.effort = chosen
					widget(c)
					return done()
				end
			end
			return done("Codex did not report reasoning levels for " .. c.model)
		end
		local filtered = vim.tbl_filter(function(m) return (m.model or m.id):find(arg, 1, true) ~= nil end, rows)
		vim.ui.select(filtered, { prompt = "Codex model", format_item = function(m) return m.model or m.id end }, function(m)
			if c.dead then return end
			if m then c.model, c.effort = m.model or m.id, m.defaultReasoningEffort; widget(c) end
			done()
		end)
	end)
end

function M.fork_points(c, done)
	history.read(c, function(turns, err)
		if err then return done(err) end
		local points = {}
		for _, t in ipairs(turns) do
			for _, b in ipairs(history.blocks({ t })) do
				if b.role == "user" then
					table.insert(points, { entryId = t.id, text = b.text })
					break
				end
			end
		end
		done(nil, { messages = points })
	end)
end

local function fork(c, target, done)
	if target ~= "" then return M.open(c, c.thread, "fork", done, target) end
	M.fork_points(c, function(err, result)
		if err then return done(err) end
		vim.ui.select(result.messages, { prompt = "Fork Codex after turn", format_item = function(m)
			return m.text:gsub("%s+", " "):sub(1, 100)
		end }, function(m)
			if c.dead then return end
			if m then M.open(c, c.thread, "fork", done, m.entryId) else done() end
		end)
	end)
end

function M.command(c, name, arg, done)
	if name == "fork" then return fork(c, arg, done) end
	if name == "sessions" or name == "resume" or name == "switch_session" then return sessions(c, arg, done) end
	if name == "strider_transcript" then return transcript(c, arg, done) end
	if name == "models" or name == "thinking" then return models(c, name, arg, done) end
	if name == "strider_review_summary" then
		local valid, note = pcall(vim.json.decode, arg)
		if not valid or type(note) ~= "table" or type(note.text) ~= "string" or not note.id then
			return done("Invalid review summary")
		end
		local content = { { type = "input_text", text = note.text } }
		return c:request("thread/inject_items", { threadId = c.thread, items = {
			{ type = "message", role = "user", content = content },
		} }, function(_, err)
			if not err then ui.append_block("review", note.text, "main"); require("strider.review").confirm_forward(note.id) end
			done(err)
		end)
	end
	done("Unavailable with the Codex backend: /" .. (name or ""))
end

return M
