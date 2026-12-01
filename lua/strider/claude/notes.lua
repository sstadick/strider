-- Claude has no append-without-running control. Retain review notes locally
-- until the next user prompt; once sent, the native transcript owns the text.
local history = require("strider.claude.history")
local store = require("strider.backend_store")
local M = {}

local function marker(id) return "[Strider review summary " .. id .. "]" end

function M.pending(c)
	local delivered, pending = {}, {}
	for _, row in ipairs(history.rows(c.session.cwd, c.thread)) do
		if type(row.message.content) == "table" then
			for _, p in ipairs(row.message.content) do
				if p.text then delivered[p.text] = true end
			end
		end
	end
	local notes, retained = store.read("claude-notes", c.thread) or {}, {}
	for _, note in ipairs(notes) do
		if not delivered[marker(note.id)] then
			table.insert(retained, note)
			if not (c.sent_notes or {})[marker(note.id)] then
				table.insert(
					pending,
					{ role = "user", content = { { type = "text", text = note.text } }, id = note.id }
				)
			end
		end
	end
	if #retained ~= #notes then store.write("claude-notes", c.thread, retained) end
	return pending
end

function M.append(c, content)
	if c.lane ~= "main" then return {} end
	local ids = {}
	c.sent_notes = c.sent_notes or {}
	for _, note in ipairs(M.pending(c)) do
		table.insert(content, { type = "text", text = marker(note.id) })
		vim.list_extend(content, note.content)
		table.insert(ids, marker(note.id))
	end
	return ids
end

function M.forward(c, arg, done)
	if c.busy then return done("Stop the current Claude turn before forwarding review notes") end
	local valid, note = pcall(vim.json.decode, arg)
	if not valid or type(note) ~= "table" or type(note.text) ~= "string" or not note.id then
		return done("Invalid review summary")
	end
	local notes = store.read("claude-notes", c.thread) or {}
	for _, saved in ipairs(notes) do
		if saved.id == note.id then return done() end
	end
	table.insert(notes, note)
	local ok, err = pcall(store.write, "claude-notes", c.thread, notes)
	if not ok then return done(err) end
	require("strider.ui").append_block("review", note.text, "main")
	require("strider.review").confirm_forward(note.id)
	done()
end

return M
