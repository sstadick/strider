"""Exercise the main log's native folds and navigation through real Neovim mappings."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


@unittest.skipUnless(shutil.which("nvim"), "requires Neovim")
class ChatJumpTests(unittest.TestCase):
    def test_turn_changes_and_references(self):
        repo = Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "lib").mkdir()
            (root / "lib" / "one file.lua").write_text("return true\n" * 100)
            (root / "two.lua").write_text("hello\n" * 20)
            script = root / "exercise.lua"
            script.write_text(r"""
vim.opt.rtp:prepend(vim.env.STRIDER_ROOT)
vim.cmd.runtime('plugin/strider.lua')
local state, ui = require('strider.state'), require('strider.ui')
state.setup({auto_jump=false})
local cwd, code_win = vim.fn.getcwd(), vim.api.nvim_get_current_win()
local session = state.ensure_session('main',cwd)
vim.cmd.edit('lib/one file.lua')
vim.bo.autoread = true
local disk = vim.fn.readfile('lib/one file.lua')
disk[81] = 'return "updated on disk"'
vim.fn.writefile(disk,'lib/one file.lua')
local log_win = ui.open_log({},'main')
local function rows() return vim.api.nvim_buf_get_lines(session.log_buf,0,-1,false) end
local function row(text)
  for i,s in ipairs(rows()) do if s:find(text,1,true) then return i end end
  error(text..' missing: '..vim.inspect(rows()))
end
local function go(line, col) vim.api.nvim_win_set_cursor(log_win, {line,col or 0}) end
local function keys(k) vim.api.nvim_feedkeys(vim.keycode(k),'mx',false) end
local function edit(id, path, patch, start)
  ui.start_chat_tool({toolName='edit',toolCallId=id,args={path=path}})
  ui.update_chat_tool({toolCallId=id,result={details={diff=patch,firstChangedLine=start}}},true)
end
ui.append_block('user','Fix the parser','main')
edit('one','lib/one file.lua','- 2 old\n+ 2 new\n+ 3 appended\n    ...\n 79 context\n-80 old\n+81 new',2)
ui.append_block('assistant','Next I will check the caller.','main')
edit('two','two.lua','-10 foo\n+10 bar',10)
edit('three',cwd..'/lib/one file.lua','+91 last',91)
local summary = row('Edited 2 files (+5 -3)')
assert(vim.fn.foldclosed(summary)==summary)
assert(row('Next I will') > row('+91'))
go(summary); keys('<CR>')
local file = row('lib/one file.lua (+4 -2)')
assert(vim.fn.foldclosed(file)==file)
go(file); keys('<CR>')
local hunk = row('@@ line 81')
assert(vim.fn.foldclosed(hunk)==-1)
go(hunk); keys('<CR>')
assert(vim.api.nvim_get_current_win()==code_win and vim.fn.line('.')==81)
assert(vim.api.nvim_buf_get_name(0)==cwd..'/lib/one file.lua' and vim.fn.getline(81)==disk[81])
vim.cmd.StriderBack()
assert(vim.api.nvim_get_current_win()==log_win and vim.fn.line('.')==hunk)
go(row('+91')); keys('g<CR>')
assert(vim.api.nvim_buf_get_name(0):match('strider://transcript/') and vim.fn.getline('$')=='+91 last')
keys('q')
ui.append_block('user','Another turn','main')
edit('four','two.lua','+12 next',12)
assert(row('Edited 1 file (+1 -0)') > row('Another turn'))
ui.append_block('assistant','See [parser](<lib/one file.lua#L12>), `two.lua:4:3`, two.lua:7, and [docs](https://example.org/docs).','main')
vim.cmd('lcd '..vim.fn.fnameescape(cwd..'/lib'))
local prose = row('See [parser]')
go(prose,5)
assert(vim.api.nvim_get_current_win()==log_win, vim.api.nvim_buf_get_name(0))
local target = require('strider.ui.chat_links').at_cursor()
assert(target and target.line == 12 and target.path == cwd..'/lib/one file.lua', vim.inspect(target))
keys('<CR>')
assert(vim.fn.line('.')==12 and vim.api.nvim_get_current_win()==code_win, vim.inspect({vim.fn.line('.'),vim.api.nvim_buf_get_name(0),vim.fn.execute('messages')}))
vim.cmd.StriderBack()
local line = vim.api.nvim_get_current_line()
go(prose,assert(line:find('two.lua:4',1,true))); keys('gf')
assert(vim.fn.line('.')==4 and vim.fn.col('.')==3)
vim.cmd.StriderBack()
go(prose,assert(line:find('two.lua:7',1,true))); keys('gf')
assert(vim.fn.line('.')==7)
vim.cmd.StriderBack()
local url
vim.ui.open=function(u) url=u end
go(prose,assert(line:find('[docs]',1,true))); keys('<CR>'); assert(not url)
keys('gx'); assert(url=='https://example.org/docs')
vim.cmd('qa!')
""")
            proc = subprocess.run(["nvim", "--headless", "-u", "NONE", "-i", "NONE", "-l", str(script)],
                                  cwd=root, env={**os.environ, "STRIDER_ROOT": str(repo)},
                                  text=True, capture_output=True, timeout=15)
            self.assertEqual(proc.returncode, 0, proc.stderr)
