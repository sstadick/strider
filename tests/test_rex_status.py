"""Check the OSC records without connecting to a user's Rex session."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


@unittest.skipUnless(shutil.which("nvim"), "requires Neovim")
class RexStatusTests(unittest.TestCase):
    def test_parallel_workers_and_dialogs(self):
        root = Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as tmp:
            probe = Path(tmp) / "rex.lua"
            probe.write_text(r"""
vim.opt.rtp:prepend(vim.env.STRIDER_ROOT)
local r, state = require('strider.rex'), require('strider.state')
local sent = {}
vim.api.nvim_ui_send = function(s) table.insert(sent,s) end
local function expect(key)
  assert(sent[#sent]:find(key,1,true), vim.inspect(sent))
end
r.open('main')
assert(#sent==0)
vim.env.REX_BLOCK='fixture'
r.open('main'); expect('state=idle')
r.start('main','prompt'); expect('state=working')
r.waiting('main','plan','permission'); expect('state=blocked'); expect('kind=permission')
local count=#sent
r.start('q-1','q'); r.finish('q-1','success'); assert(#sent==count)
r.waiting('main','question','question')
r.answered('main','plan'); expect('kind=question')
r.answered('main','question'); expect('state=working')
r.start('q-2','q'); r.finish('main','success'); expect('state=working')
r.finish('q-2','cancel'); expect('state=idle')
r.start('main','prompt'); r.close('main',true); expect('state=error')
r.start('q-1','q'); r.finish('q-1','success'); expect('state=done')
state.setup({rex_status=false}); expect('state=clear')
count=#sent; r.open('main'); r.start('main','prompt'); assert(#sent==count)
state.setup({rex_status=true}); vim.env.TMUX='fixture'
r.start('main','prompt')
assert(sent[#sent]:sub(1,10)=='\27Ptmux;\27\27]' and sent[#sent]:sub(-2)=='\27\\')
r.clear(); expect('state=clear'); assert(sent[#sent]:find('id=strider/'..vim.fn.getpid(),1,true))
vim.cmd('qa!')
""")
            env = {k: v for k, v in os.environ.items() if k not in {"REX_BLOCK", "TMUX"}}
            proc = subprocess.run(["nvim", "--headless", "-u", "NONE", "-i", "NONE", "-l", str(probe)],
                                  capture_output=True, text=True, timeout=10, env={**env, "STRIDER_ROOT": str(root)})
            self.assertEqual(proc.returncode, 0, proc.stderr)
