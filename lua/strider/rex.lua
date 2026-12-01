-- One OSC 7501 record per editor. A question in one lane remains visible
-- when another lane finishes. Only Strider's fixed operation names leave Nvim.
local M = {}
local lanes, last = {}, nil
local id = "strider/" .. vim.fn.getpid()
local names = { prompt = "Chat", q = "Question", search = "Search", patch = "Patch",
	review = "Review", plan = "Plan", command = "Command" }

local function send(state, message, kind)
	if not vim.env.REX_BLOCK or vim.env.REX_BLOCK == "" or not vim.api.nvim_ui_send then return end
	if not require("strider.state").get_config().rex_status and state ~= "clear" then return end
	local body = "id=" .. id .. ":state=" .. state .. ":app=strider"
	if message then body = body .. ":title=" .. vim.base64.encode("Strider") .. ":msg=" .. vim.base64.encode(message) end
	if kind then body = body .. ":kind=" .. kind end
	if last == body or (state == "clear" and not last) then return end
	local osc = "\27]7501;" .. body .. "\27\\"
	if vim.env.TMUX then osc = "\27Ptmux;" .. osc:gsub("\27", "\27\27") .. "\27\\" end
	vim.api.nvim_ui_send(osc)
	last = state ~= "clear" and body or nil
end

local function refresh(fallback)
	local working
	for _, lane in ipairs(vim.fn.sort(vim.tbl_keys(lanes))) do
		local activity = lanes[lane]
		for _, kind in pairs(activity.waiting) do
			local message = kind == "permission" and " needs approval" or " needs an answer"
			return send("blocked", activity.name .. message, kind)
		end
		if activity.working then working = working or activity.name end
	end
	if working then send("working", working .. " is working")
	elseif fallback then send(fallback.state, fallback.message) end
end

local function get(lane)
	lane = lane or "main"
	if not lanes[lane] then lanes[lane] = { name = lane == "main" and "Chat" or "Strider", waiting = {} } end
	return lanes[lane]
end

function M.open(lane)
	get(lane)
	if not last then refresh({ state = "idle", message = "Ready" }) end
end

function M.start(lane, operation)
	local activity = get(lane)
	activity.name, activity.working = names[operation] or "Strider", true
	refresh()
end

function M.waiting(lane, request_id, kind)
	if not request_id then return end
	get(lane).waiting[request_id] = kind
	refresh()
end

function M.answered(lane, request_id)
	local activity = lanes[lane or "main"]
	if not activity or not activity.waiting[request_id] then return end
	activity.waiting[request_id] = nil
	refresh({ state = "idle", message = "Ready" })
end

function M.finish(lane, status)
	local activity = lanes[lane or "main"]
	if not activity then return end
	activity.working, activity.waiting = false, {}
	local state = status == "cancel" and "idle" or status == "error" and "error" or "done"
	local suffix = state == "idle" and " stopped" or state == "error" and " failed" or " finished"
	refresh({ state = state, message = activity.name .. suffix })
end

function M.close(lane, exited)
	local activity = lanes[lane]
	lanes[lane] = nil
	if exited and activity and (activity.working or next(activity.waiting)) then
		refresh({ state = "error", message = activity.name .. " worker exited" })
	else
		refresh(next(lanes) and { state = "idle", message = "Ready" } or { state = "clear" })
	end
end

function M.clear()
	lanes = {}
	send("clear")
end

return M
