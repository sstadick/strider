local sessions = require("strider.claude.sessions")
local history = require("strider.claude.history")
local M = {}

local function models(c, arg, done)
	local rows = vim.tbl_filter(function(m) return m.value:find(arg, 1, true) ~= nil end, c.models or {})
	vim.ui.select(
		rows,
		{ prompt = "Claude model", format_item = function(m) return m.displayName or m.value end },
		function(m)
			if c.dead then return end
			if not m then return done() end
			c:request({ subtype = "set_model", model = m.value }, function(_, err)
				if not err then
					c.model, c.model_choice = m.value, m.value
					sessions.widget(c)
				end
				done(err)
			end)
		end
	)
end

local function thinking(c, arg, done)
	local model
	for _, m in ipairs(c.models or {}) do
		if m.value == c.model_choice then
			model = m
			break
		end
	end
	local levels = model and model.supportedEffortLevels or {}
	if #levels == 0 then return done("Claude did not report effort levels for " .. (c.model or "default")) end
	local index = vim.fn.index(levels, c.effort or "")
	local chosen = arg ~= "" and arg or levels[(index + 1) % #levels + 1]
	if not vim.tbl_contains(levels, chosen) then return done("Supported effort: " .. table.concat(levels, ", ")) end
	local old = c.effort
	c.effort = chosen
	sessions.reconfigure(c, function(err)
		if err then c.effort = old end
		done(err)
	end, c.schema)
end

local function transcript(c, arg, done)
	local valid, query = pcall(vim.json.decode, arg)
	if not valid or type(query) ~= "table" or not query.token then return done("Invalid transcript request") end
	local blocks = vim.list_extend(require("strider.handoff").blocks(c.prefix), history.blocks(c.session.cwd, c.thread))
	local text = require("strider.codex.history").detail(blocks, query)
	local s = c.session
	if s.detail_token == query.token then
		local callback = s.detail_callback
		s.detail_token, s.detail_callback = nil, nil
		if callback then
			callback(text or "")
		else
			require("strider.ui.transcript").show_text("Claude transcript", text or "(no retained output)")
		end
	end
	done()
end

local function compact(c, data, done)
	if c.busy then return done("Stop the current Claude turn before compacting") end
	require("strider.claude.notes").pending(c)
	c.busy, c.aborted, c.compact_done = true, false, done
	c.api_error, c.last_text, c.result, c.tasks = nil, nil, nil, {}
	local sent = c:write({
		type = "user",
		session_id = c.thread,
		message = {
			role = "user",
			content = "/compact" .. (data.customInstructions and (" " .. data.customInstructions) or ""),
		},
	})
	if not sent then
		require("strider.claude.events").finish(c, { is_error = true, result = "Could not start compaction" })
	end
end

function M.route(c, kind, data, done)
	if kind == "new_session" then return sessions.open(c, nil, "new", done) end
	if kind == "compact" then return compact(c, data, done) end
	if kind ~= "prompt" then return done("Unavailable with the Claude backend: " .. kind) end
	local text = data.message or ""
	local name, arg = text:match("^/([%w_%-]+)%s*(.*)$")
	if data.images or not name or require("strider.agent.lanes").operations[name] then
		return require("strider.claude.turns").start(c, name, arg or text, data.images, done)
	end
	if name == "sessions" or name == "resume" or name == "switch_session" then return sessions.pick(c, arg, done) end
	if name == "models" then return models(c, arg, done) end
	if name == "thinking" then return thinking(c, arg, done) end
	if name == "strider_transcript" then return transcript(c, arg, done) end
	if name == "strider_review_summary" then return require("strider.claude.notes").forward(c, arg, done) end
	done("Unavailable with the Claude backend: /" .. name)
end

return M
