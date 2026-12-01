-- Manual folds work while another window is in Insert mode. Neovim defers
-- expression-fold recomputation then, which is normally when chat is reading RPC.
local M = {}

local function at(win, row, keys)
	vim.api.nvim_win_set_cursor(win, { row, 0 })
	vim.cmd("silent! normal! " .. keys)
end

local function with_view(win, fn)
	vim.api.nvim_win_call(win, function()
		local view = vim.fn.winsaveview()
		fn()
		vim.fn.winrestview(view)
	end)
end

-- Remove only this activity's folds, recording the per-window choices before
-- changing its rows. Neighbouring turns and other splits keep their own folds.
function M.take(buf, start, block)
	local choices = {}
	if not start or (not block.fold and #(block.inner_folds or {}) == 0) then return choices end
	for _, win in ipairs(vim.fn.win_findbuf(buf)) do
		if vim.w[win].strider_fold_buf == buf then
			with_view(win, function()
				local row = start + 1
				local outer = block.fold and vim.fn.foldlevel(row) > 0
				local open = outer and vim.fn.foldclosed(row) == -1
				if outer and not open then at(win, row, "zo") end
				local inner = {}
				for _, t in ipairs(block.inner_folds or {}) do
					local n = row + t.first
					inner[t] = vim.fn.foldclosed(n) == -1
					if not outer and vim.fn.foldlevel(n) > 0 then at(win, n, "zD") end
				end
				if outer then at(win, row, "zD") end
				choices[win] = { open = open, inner = inner }
			end)
		end
	end
	return choices
end

function M.apply(win, start, block, choice)
	if not block.fold and #(block.inner_folds or {}) == 0 then return end
	with_view(win, function()
		local row = start + 1
		for _, t in ipairs(block.inner_folds or {}) do
			vim.cmd(("%d,%dfold"):format(row + t.first, row + t.last))
			if choice and choice.inner[t] then at(win, row + t.first, "zo") end
		end
		if block.fold then
			vim.cmd(("%d,%dfold"):format(row, start + #block.rows))
			if choice and choice.open then at(win, row, "zo") end
		end
	end)
end

function M.configure(win)
	local buf = vim.api.nvim_win_get_buf(win)
	if vim.w[win].strider_fold_buf == buf and vim.wo[win].foldmethod == "manual" then return false end
	vim.w[win].strider_fold_buf = buf
	local wo = vim.wo[win]
	wo.foldmethod, wo.foldtext, wo.foldminlines, wo.foldenable = "manual", "getline(v:foldstart)", 0, true
	vim.api.nvim_win_call(win, function() vim.opt_local.fillchars:append({ fold = " " }) end)
	with_view(win, function() vim.cmd("silent! normal! zE") end)
	return true
end

return M
