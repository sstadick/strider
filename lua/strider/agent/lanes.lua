local state = require("strider.state")
local M = {}

M.operations = { prompt = true, search = true, patch = true, review = true, plan = true }
M.instructions = {
	search = "Search the project. Return only matching locations as /absolute/path:line:column,count,notes (1-based). One result per line, no Markdown.",
	patch = "Apply the requested local patch within the given file and range. Summarize what changed.",
	review = "Explain the current Strider review stop or answer the reviewer's question. Keep this walkthrough read-only.",
	plan = require("strider.agent.review").instructions,
}
M.read_only_instruction = "Strider read-only mode is ON for this turn. Inspect and explain only. Do not change files or project state. If an edit is needed, describe it. In main chat the user can enable edits with :StriderChatReadOnly off."
M.write_instruction = "Strider read-only mode is OFF for this turn. You may make the changes requested by the user."

function M.read_only(session, operation)
	if operation == "search" or operation == "review" then return true end
	if session.lane == "main" then return session.chat_read_only ~= false end
	return session.lane ~= "patch"
end

function M.profile(session, models)
	models = models or {}
	if state.is_q_lane(session.lane) then return models[session.model_label] or models.q or {} end
	local key = ({ main = "chat", flow = "search" })[session.lane] or session.lane
	return models[key] or {}
end

return M
