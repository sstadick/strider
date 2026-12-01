local highlights = require("strider.ui.highlights")
local state = require("strider.state")

local M = {}

local ns = vim.api.nvim_create_namespace("strider-log")
local G = highlights.groups
local tool_hl = G.log_tool
local path_hl = G.log_path
local muted_hl = G.log_muted
local diff_stats_hl = G.log_diff_stats
local output_hl = G.log_tool_output
local output_gutter_hl = G.log_tool_output_gutter
local output_meta_hl = G.log_tool_output_meta
local output_error_hl = G.log_tool_output_error

local tool_verbs = {
	read = "Explored",
	edit = "Edited",
	write = "Wrote",
	bash = "Ran",
	grep = "Explored",
	find = "Explored",
	ls = "Explored",
	subagent = "Delegated",
}

local function highlight_tool_header(buf, row, tool_name, path, suffix)
	local verb = tool_verbs[tool_name] or "Ran"
	pcall(vim.api.nvim_buf_set_extmark, buf, ns, row, 0, {
		end_row = row + 1,
		hl_group = tool_hl,
		priority = 10,
	})
	if path and path ~= "" then
		local prefix_len = #("• " .. verb .. " ")
		pcall(vim.api.nvim_buf_set_extmark, buf, ns, row, prefix_len, {
			end_row = row,
			end_col = prefix_len + #path,
			hl_group = path_hl,
			priority = 11,
		})
		if suffix and suffix ~= "" then
			pcall(vim.api.nvim_buf_set_extmark, buf, ns, row, prefix_len + #path, {
				end_row = row,
				end_col = prefix_len + #path + #suffix,
				hl_group = diff_stats_hl,
				priority = 11,
			})
		end
	end
end

function M.update_tool_line(row, tool_name, path, suffix, lane)
	lane = state.normalize_lane(lane)
	local session = state.get_session(lane)
	local buf = session and session.log_buf
	if not buf or not vim.api.nvim_buf_is_valid(buf) or not row then
		return
	end
	local verb = tool_verbs[tool_name] or "Ran"
	local detail = path and path ~= "" and (" " .. path .. (suffix or "")) or ""
	pcall(vim.api.nvim_buf_clear_namespace, buf, ns, row, row + 1)
	vim.api.nvim_buf_set_lines(buf, row, row + 1, false, { "• " .. verb .. detail })
	highlight_tool_header(buf, row, tool_name, path, suffix)
end

function M.append_tool_line(tool_name, path, range, lane, deps)
	local buf = deps.ensure_log_buffer(lane)
	local verb = tool_verbs[tool_name] or "Ran"

	if not buf or not vim.api.nvim_buf_is_valid(buf) then
		deps.append(
			{ string.format("• %s", verb), string.format("  └ %s %s%s", tool_name, path or "", range or "") },
			lane
		)
		return
	end

	if tool_name == "edit" and path and path ~= "" then
		local start_row = vim.api.nvim_buf_line_count(buf)
		deps.append({ string.format("• %s %s", verb, path) }, lane)
		highlight_tool_header(buf, start_row, tool_name, path, nil)
		return
	end

	local header = string.format("• %s", verb)
	local detail = string.format("  └ %s %s%s", tool_name, path or "", range or "")
	local start_row = vim.api.nvim_buf_line_count(buf)
	deps.append({ header, detail }, lane)

	pcall(vim.api.nvim_buf_set_extmark, buf, ns, start_row, 0, {
		end_row = start_row + 1,
		hl_group = tool_hl,
		priority = 10,
	})
	local path_text = (path or "") .. (range or "")
	if path_text ~= "" then
		local prefix_len = #("  └ " .. tool_name .. " ")
		pcall(vim.api.nvim_buf_set_extmark, buf, ns, start_row + 1, prefix_len, {
			end_row = start_row + 1,
			end_col = prefix_len + #path_text,
			hl_group = path_hl,
			priority = 10,
		})
	end
	pcall(vim.api.nvim_buf_set_extmark, buf, ns, start_row + 1, 0, {
		end_row = start_row + 1,
		end_col = #"  └ ",
		hl_group = muted_hl,
		priority = 8,
	})
end

function M.mark_tool_header(tool_call_id, lane)
	if not tool_call_id then
		return
	end
	lane = state.normalize_lane(lane)
	local session = state.get_session(lane)
	local buf = session and session.log_buf
	if not buf or not vim.api.nvim_buf_is_valid(buf) then
		return
	end
	local row = math.max(vim.api.nvim_buf_line_count(buf) - 2, 0)
	session.tool_marks[tool_call_id] = vim.api.nvim_buf_set_extmark(buf, ns, row, 0, {})
end

function M.pop_tool_insert_row(tool_call_id, lane)
	if not tool_call_id then
		return nil
	end
	lane = state.normalize_lane(lane)
	local session = state.get_session(lane)
	local buf = session and session.log_buf
	if not buf or not vim.api.nvim_buf_is_valid(buf) then
		return nil
	end
	local marks = session.tool_marks
	local mark_id = marks and marks[tool_call_id]
	if not mark_id then
		return nil
	end
	marks[tool_call_id] = nil
	local ok, pos = pcall(vim.api.nvim_buf_get_extmark_by_id, buf, ns, mark_id, {})
	pcall(vim.api.nvim_buf_del_extmark, buf, ns, mark_id)
	if ok and pos and pos[1] then
		return pos[1] + 1
	end
	return nil
end

local TOOL_OUTPUT_MAX_LINES = 5
local TOOL_OUTPUT_HEAD_LINES = math.floor((TOOL_OUTPUT_MAX_LINES - 1) / 2)
local TOOL_OUTPUT_TAIL_LINES = TOOL_OUTPUT_MAX_LINES - 1 - TOOL_OUTPUT_HEAD_LINES

-- The Pi history projection uses this same small head/tail envelope.
function M.preview(text, tail_only)
	if type(text) ~= "string" or text == "" then return nil end
	local lines = vim.split(text, "\n", { plain = true })
	while #lines > 0 and (lines[#lines] == "" or lines[#lines]:match("^%[%d+ more lines in file%..-%]$")) do
		table.remove(lines)
	end
	if #lines == 0 then return nil end
	if tail_only and #lines > TOOL_OUTPUT_MAX_LINES then
		lines = vim.list_slice(lines, #lines - TOOL_OUTPUT_MAX_LINES + 1)
	end
	local head, tail = lines, {}
	if #lines > TOOL_OUTPUT_MAX_LINES then
		head = vim.list_slice(lines, 1, TOOL_OUTPUT_HEAD_LINES)
		tail = vim.list_slice(lines, #lines - TOOL_OUTPUT_TAIL_LINES + 1)
	end
	local function clip(line)
		return vim.fn.strchars(line) > 512 and vim.fn.strcharpart(line, 0, 512) .. "…" or line
	end
	return { count = #lines, head = vim.tbl_map(clip, head), tail = vim.tbl_map(clip, tail) }
end

local function tool_output_ellipsis(omitted)
	return string.format("… +%d lines", omitted)
end

local function add_fenced_tool_segment(lines, all_lines, lang, first_line, last_line)
	if not first_line or not last_line or first_line > last_line then
		return
	end
	lines[#lines + 1] = lang and ("```" .. lang) or "```"
	for i = first_line, last_line do
		lines[#lines + 1] = all_lines[i]
	end
	lines[#lines + 1] = "```"
end

local compact_output_prefix = "  │ "
local compact_output_gutter = "  │"

local function compact_count_label(opts, count)
	if not opts.count_label and not opts.count_singular and not opts.count_plural then
		return nil
	end
	if count == 1 then
		return opts.count_singular or opts.count_label or opts.count_plural
	end
	return opts.count_plural or opts.count_label or opts.count_singular
end

local function compact_status_line(status)
	local code = tonumber(status)
	if not code then
		return nil, nil
	end
	if code == 0 then
		return "  ✓ exited 0", "meta"
	end
	return string.format("  ✗ exited %d", code), "error"
end

local function add_compact_extmarks(buf, start_row, roles, items)
	for offset, role in ipairs(roles) do
		local row = start_row + offset - 1
		local line = items[offset] or ""
		if role == "row" then
			pcall(vim.api.nvim_buf_set_extmark, buf, ns, row, #"  ", {
				end_row = row,
				end_col = #compact_output_gutter,
				hl_group = output_gutter_hl,
				priority = 10,
			})
			if #line > #compact_output_prefix then
				pcall(vim.api.nvim_buf_set_extmark, buf, ns, row, #compact_output_prefix, {
					end_row = row,
					end_col = #line,
					hl_group = output_hl,
					priority = 9,
				})
			end
		elseif role == "meta" or role == "error" then
			pcall(vim.api.nvim_buf_set_extmark, buf, ns, row, 0, {
				end_row = row + 1,
				hl_group = role == "error" and output_error_hl or output_meta_hl,
				priority = 10,
			})
		end
	end
end

-- Return rows and their decoration independently of where they are inserted.
function M.output_rows(preview, lang, compact)
	if not preview then return {}, {} end
	local lines, roles = {}, {}
	local function add(line, role)
		lines[#lines + 1], roles[#roles + 1] = line, role
	end
	local function segment(part)
		if #part == 0 then return end
		if not compact then
			add_fenced_tool_segment(lines, part, lang, 1, #part)
			while #roles < #lines do roles[#roles + 1] = "code" end
			return
		end
		for _, line in ipairs(part) do add(compact_output_prefix .. line, "row") end
	end
	local count_label = compact and compact_count_label(compact, preview.count)
	if count_label then add(string.format("  %d %s", preview.count, count_label), "meta") end
	segment(preview.head)
	local omitted = preview.count - #preview.head - #preview.tail
	if omitted > 0 then
		add((compact and "  " or "") .. tool_output_ellipsis(omitted), "meta")
		segment(preview.tail)
	end
	local status, role = compact_status_line(compact and compact.status)
	if status then add(status, role) end
	return lines, roles
end

M.highlight_output = add_compact_extmarks

local function append_output(text, lang, compact, lane, opts, deps)
	local session = state.get_session(lane)
	local buf = session and session.log_buf
	if not buf or not vim.api.nvim_buf_is_valid(buf) then return end
	local lines, roles = M.output_rows(M.preview(text), lang, compact)
	if #lines == 0 then return end
	lines[#lines + 1] = ""
	local row = opts and opts.insert_at or vim.api.nvim_buf_line_count(buf)
	vim.api.nvim_buf_set_lines(buf, row, row, false, lines)
	add_compact_extmarks(buf, row, roles, lines)
	deps.scroll(buf)
end

function M.append_tool_output(text, lang, lane, opts, deps)
	append_output(text, lang, nil, lane, opts, deps)
end

function M.append_compact_tool_output(text, tool_opts, lane, opts, deps)
	highlights.ensure()
	append_output(text, nil, tool_opts or {}, lane, opts, deps)
end

return M
