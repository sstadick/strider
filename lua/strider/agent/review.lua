local M = {}

local function object(properties)
	return { type = "object", properties = properties, additionalProperties = false, required = vim.tbl_keys(properties) }
end

local text, line = { type = "string" }, { type = "integer" }
local stop = object({
	path = text, startLine = line, endLine = line, firstLineText = text, title = text,
	why = text, summary = text, explanation = text,
	annotations = { type = "array", items = object({
		kind = { type = "string", enum = { "line", "block" } }, text = text,
		line = { type = { "integer", "null" } }, startLine = { type = { "integer", "null" } },
		endLine = { type = { "integer", "null" } },
	}) },
})
M.schema = object({
	scope = { type = "string", enum = { "selection", "diff", "free" } },
	base = { type = { "string", "null" } }, stops = { type = "array", items = stop },
})
M.instructions = [[Plan a read-only Strider walkthrough in teaching order. Read the files before choosing stops.
Each stop covers at most 40 lines. Use absolute 1-based line numbers and copy the actual first line into firstLineText.
Provide a short title, one-sentence why, a concise summary and a grounded explanation. Use annotations sparingly.
Cover the selected range or diff when supplied. Set base to the git base ref for a diff, otherwise null.]]

function M.ingest(text)
	local ok, plan = pcall(vim.json.decode, text or "", { luanil = { object = true } })
	if not ok or type(plan) ~= "table" or type(plan.stops) ~= "table"
		or (plan.scope == "diff" and not plan.base) then return false end
	return require("strider.review").ingest_plan(plan) ~= nil
end

return M
