"""Window color isolation and real colorscheme loading through Strider's public API."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


@unittest.skipUnless(shutil.which("nvim"), "requires Neovim")
class ChatThemeTests(unittest.TestCase):
    def test_theme_follows_chat_buffers_and_preserves_editor_colors(self):
        root = Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as temp:
            fixture = Path(temp)
            (fixture / "colors").mkdir()
            (fixture / "colors" / "strider_test.lua").write_text("""
                vim.o.background = 'light'
                vim.g.colors_name = 'strider_test'
                vim.g.ran_chat_scheme = true
                vim.api.nvim_set_hl(0,'Normal',{fg='#132435',bg='#fbf7f1'})
                vim.api.nvim_set_hl(0,'Comment',{fg='#584859'})
                vim.api.nvim_set_hl(0,'CursorLine',{bg='#eee7df'})
            """)
            probe = fixture / "probe.lua"
            probe.write_text(r"""
vim.opt.rtp:prepend(vim.env.STRIDER_ROOT)
vim.opt.rtp:prepend(vim.env.STRIDER_FIXTURE)
vim.cmd.runtime('plugin/strider.lua')
vim.o.background = 'dark'
vim.cmd.colorscheme('habamax')
local state, ui = require('strider.state'), require('strider.ui')
require('strider').setup({chat_theme='strider_test', log_buffer_name='strider://project-chat'})
local code = vim.api.nvim_get_current_win()
local global = vim.api.nvim_get_hl(0,{name='Normal',link=false})
local function ns(win) return vim.api.nvim_get_hl_ns({winid=win}) end
local function theme(name) return vim.api.nvim_get_namespaces()['strider-chat-theme-'..name] end
local function using(win,name) return theme(name) and ns(win)==theme(name) end
local code_ns = ns(code)
assert(not theme('strider_test'))
state.ensure_session('main',vim.fn.getcwd())
local log = ui.open_log({},'main')
local compose = ui.open_compose(function() end)
assert(vim.wait(3000,function() return using(log,'strider_test') and using(compose,'strider_test') end))
assert(vim.api.nvim_get_hl(ns(log),{name='Normal',link=false}).bg==0xfbf7f1)
assert(not vim.g.ran_chat_scheme and vim.g.colors_name=='habamax' and vim.o.background=='dark')
assert(vim.deep_equal(global,vim.api.nvim_get_hl(0,{name='Normal',link=false})) and ns(code)==code_ns)

ui.append_block('user','Pinned prompt','main')
ui.append_block('assistant',('line\n'):rep(70),'main')
vim.api.nvim_win_call(log,function() vim.cmd('normal! G'); vim.cmd.redraw() end)
require('strider.log_pin').refresh_for_window(log)
local pin=vim.w[log].strider_log_pin_win
assert(pin and using(pin,'strider_test'))

require('strider.ui.transcript').show_text('Tool','retained')
assert(using(vim.api.nvim_get_current_win(),'strider_test'))
vim.cmd.close()
vim.api.nvim_set_current_win(log)
vim.cmd.split()
local extra=vim.api.nvim_get_current_win()
assert(using(extra,'strider_test'))
vim.cmd.enew()
assert(not using(extra,'strider_test'))
local custom=vim.api.nvim_create_namespace('source-window-theme')
vim.api.nvim_win_set_hl_ns(extra,custom)
local source=vim.api.nvim_get_current_buf()
vim.api.nvim_win_set_buf(extra,vim.api.nvim_win_get_buf(log))
assert(using(extra,'strider_test'))
vim.api.nvim_win_set_buf(extra,source)
assert(ns(extra)==custom)
vim.cmd.close()

state.ensure_session('review',vim.fn.getcwd())
local review=ui.open_log({},'review')
assert(not using(review,'strider_test'))
vim.cmd.StriderChatTheme('codex')
assert(vim.wait(3000,function() return using(compose,'codex') and using(log,'codex') end))
assert(vim.api.nvim_get_hl(ns(compose),{name='Normal',link=false}).bg==0x17191d)
vim.cmd.colorscheme('elflord')
assert(using(log,'codex') and ns(code)==code_ns and not using(review,'codex'))
vim.cmd.StriderChatTheme('off')
assert(not using(log,'codex') and not using(compose,'codex') and ns(code)==code_ns)
local warning
vim.notify=function(text) warning=text end
vim.cmd.StriderChatTheme('missing-strider-test-theme')
assert(vim.wait(3000,function() return warning and warning:find('missing-strider-test-theme',1,true) end))
assert(vim.g.colors_name=='elflord' and not using(log,'codex'))
vim.cmd('qa!')
""")
            env = {**os.environ, "STRIDER_ROOT": str(root), "STRIDER_FIXTURE": temp}
            result = subprocess.run(["nvim", "--headless", "-u", "NONE", "-i", "NONE", "-l", str(probe)],
                                    cwd=fixture, env=env, capture_output=True, text=True, timeout=15)
            self.assertEqual(0, result.returncode, result.stderr)
