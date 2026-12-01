"""Readable table cells without rewriting saved or copied Markdown."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from tests.support.tmux_nvim import TmuxNvimHarness

ROOT = Path(__file__).resolve().parents[1]


class MarkdownTableTests(unittest.TestCase):
    def lua(self, source):
        with tempfile.TemporaryDirectory(prefix="strider-tables-") as directory:
            script = Path(directory) / "test.lua"
            script.write_text("vim.opt.rtp:prepend(" + json.dumps(str(ROOT)) + ")\n" + source)
            proc = subprocess.run(["nvim", "--headless", "-u", "NONE", "-l", str(script)],
                                  capture_output=True, text=True, timeout=15,
                                  env={**os.environ, "XDG_STATE_HOME": directory})
            self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)

    def test_wrap_preserves_unicode_long_words_and_inline_formatting(self):
        self.lua(r'''
local text = require("strider.ui.table_text")
local chunks = text.parse([[**Bold** and `a\|b` with [label](https://example.com), 東京 and café.<br>Next]])
local joined = {}; for _, chunk in ipairs(chunks) do joined[#joined+1] = chunk[1] end
assert(table.concat(joined) == "Bold and a|b with label, 東京 and café.\nNext", vim.inspect(chunks))
assert(chunks[1][2] == "@markup.strong")
local original = table.concat(joined) .. string.rep("longword", 15)
chunks[#chunks+1] = {string.rep("longword", 15), "Normal"}
local wrapped, recovered = text.wrap(chunks, 12), {}
for _, row in ipairs(wrapped) do
    assert(text.width(row) <= 12, vim.inspect(row))
    for _, chunk in ipairs(row) do recovered[#recovered+1] = chunk[1] end
end
assert(table.concat(recovered):gsub("%s", "") == original:gsub("%s", ""))
''')

    def test_widths_alignment_empty_cells_and_narrow_fallback(self):
        self.lua(r'''
local layout, text = require("strider.ui.table_layout"), require("strider.ui.table_text")
assert(vim.deep_equal(layout.cells([[| a\|b | `x\|y` ||]]), {[[a\|b]], [[`x\|y`]], ""}))
local source = {"Mark | Slide | Change", ":--- | ---: | :---:",
    "#1 | 2 | " .. string.rep("a long explanation ", 20), "#2 | | finalword"}
for _, width in ipairs({20, 40, 80, 190}) do
    local rows, top = layout.render(source, width)
    assert(#rows == #source)
    if top then assert(text.width(top) <= width) end
    local found = false
    for _, lines in ipairs(rows) do for _, line in ipairs(lines) do
        assert(text.width(line) <= width, vim.inspect({width=width,line=line}))
        for _, chunk in ipairs(line) do if chunk[1]:find("finalword",1,true) then found = true end end
    end end
    assert(found, "Last cell must stay visible")
end
local rows = layout.render({"A | B", ":--- | ---:", "x | y", "longer | z"}, 60)
local function plain(chunks) return table.concat(vim.tbl_map(function(c) return c[1] end, chunks)) end
assert(plain(rows[3][1]):find("│ x      │ y │",1,true), plain(rows[3][1]))
''')

    def test_live_tables_resize_restore_and_leave_normal_markdown_alone(self):
        with TmuxNvimHarness(ROOT, ROOT / "tests/fixtures/app") as h:
            h._run("tmux", "resize-window", "-t", h.session_name, "-x", "110", "-y", "36")
            self.assertTrue(h.lua_bool(r'''(function()
                vim.cmd('packadd render-markdown.nvim')
                require('render-markdown').setup({})
                local ui, state = require('strider.ui'), require('strider.state')
                local s = state.ensure_session('main', vim.fn.getcwd())
                local win = ui.open_log({},'main'); vim.api.nvim_set_current_win(win); vim.cmd('only')
                local body = '## Changes\n\n| Mark | Change |\n|---|---|\n| #1 | '
                    .. string.rep('long description ',14) .. '**finalword** |\n| #2 | `code` and [label](https://github.com) |'
                    .. '\n\n```markdown\n| literal | source |\n|---|---|\n| not | a rendered table |\n```\n\nAfter.'
                ui.append_block('assistant',body,'main')
                local original = vim.api.nvim_buf_get_lines(s.log_buf,0,-1,false)
                local tables = require('strider.ui.markdown_tables')
                tables.refresh(s.log_buf)
                local ns = vim.api.nvim_create_namespace('strider-markdown-tables')
                local function marks() return vim.api.nvim_buf_get_extmarks(s.log_buf,ns,0,-1,{details=true}) end
                local function height()
                    local n=0
                    for _, mark in ipairs(marks()) do
                        n=n+#(mark[4].virt_lines or {})
                        assert(mark[2]<8, 'Do not render table syntax inside fenced code')
                    end
                    return n
                end
                local wide = height(); assert(wide > 0)
                vim.cmd('vsplit'); vim.api.nvim_win_set_width(0,35)
                assert(vim.wait(1000,function() return height()>wide end), 'Resize should rewrap cells')
                assert(vim.deep_equal(original,vim.api.nvim_buf_get_lines(s.log_buf,0,-1,false)))
                local narrow = height()
                vim.cmd('close')
                assert(vim.wait(1000,function() return height()<narrow end), 'Closing a narrow split should expand the table')
                ui.restore_chat_history(s,{reason='resume',blocks={{role='assistant',text=body}}})
                tables.refresh(s.log_buf)
                assert(height()>0)
                assert(table.concat(vim.api.nvim_buf_get_lines(s.log_buf,0,-1,false),'\n'):find(body,1,true))
                local normal = vim.api.nvim_create_buf(true,false); vim.bo[normal].filetype='markdown'
                local renderer = require('render-markdown.state')
                assert(renderer.get(normal).pipe_table.enabled)
                assert(not renderer.get(s.log_buf).pipe_table.enabled)
                return true
            end)()'''))
            h.send("g", "g")
            screen = h.capture_pane()
            self.assertIn("Mark", screen)
            self.assertIn("long description", screen)
            self.assertNotIn("󰊤", screen, "Original inline icons must not leak through table rows")


if __name__ == "__main__":
    unittest.main()
