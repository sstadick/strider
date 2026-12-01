import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SETUP = """
vim.opt.rtp:prepend(vim.env.STRIDER_ROOT)
vim.cmd("runtime plugin/strider.lua")
local mod, state, rpc, ui = require("strider"), require("strider.state"), require("strider.rpc"), require("strider.ui")
mod.setup({ backend = "codex", pi_cmd = {"pi-must-never-run"}, codex_cmd = {
    vim.env.TEST_PYTHON, vim.env.STRIDER_ROOT .. "/tests/support/fake_codex.py"},
    codex_models = { fast = { model = "fast-fixture" } } })
local function wait(fn)
    assert(vim.wait(4000, fn), vim.api.nvim_exec2("messages", {output=true}).output)
end
local function idle(lane)
    wait(function() return state.get_session(lane) and not state.peek_pending_request(lane) end)
end
local submit
local open = ui.open_chat_split
ui.open_chat_split = function(cb) submit = cb; return open(cb) end
ui.open_prompt_editor = function(_, cb, opts) cb(opts.prefill) end
vim.ui.select = function(_, _, cb) cb(nil) end
vim.cmd.edit("sample.py")
"""


@unittest.skipUnless(shutil.which("nvim"), "requires Neovim")
class CodexBackendTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.work = Path(tmp.name)
        (self.work / "sample.py").write_text("x = 3\n")

    def editor(self, script):
        source = self.work / "test.lua"
        source.write_text(SETUP + script)
        proc = subprocess.run(["nvim", "--headless", "-n", "-i", "NONE", "-u", "NONE", "-l", str(source)],
                              cwd=self.work, capture_output=True, text=True, timeout=20,
                              env={**os.environ, "HOME": str(self.work), "STRIDER_ROOT": str(ROOT), "TEST_PYTHON": sys.executable,
                                   "XDG_STATE_HOME": str(self.work / "state")})
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)

    def requests(self, lane, method):
        rows = (self.work / ("wire-" + lane)).read_text().splitlines()
        return [r["params"] for r in map(json.loads, rows) if r["method"] == method]

    def test_chat_lifecycle_and_resume(self):
        self.editor("""
vim.cmd.StriderChat()
assert(submit("WAIT"))
local s = state.get_session("main")
wait(function() return s.adapter.turn end)
assert(submit("please steer"))
vim.cmd.StriderStop()
idle("main")
assert(s.last_error == "Turn aborted")
vim.cmd.StriderChatReadOnly("off")
assert(submit("hello"))
idle("main")
assert(s.last_summary == "reply from main")
local key = string.rep("a", 32)
local dir = vim.fs.joinpath(vim.env.HOME, ".cache", "strider", "pastes", key)
vim.fn.mkdir(dir, "p")
vim.fn.writefile({"first fixture"}, dir.."/1.png")
vim.fn.writefile({"second fixture"}, dir.."/2.png")
assert(submit("Compare ![sheet](strider-image:"..key.."/1) and ![frame](strider-image:"..key.."/2)"))
idle("main")
vim.cmd.StriderResume("saved")
idle("main")
assert(s.adapter.thread == "saved")
""")
        turns = self.requests("main", "turn/start")
        self.assertEqual([t["sandboxPolicy"]["type"] for t in turns], ["readOnly", "dangerFullAccess", "dangerFullAccess"])
        self.assertIn("read-only mode is ON", turns[0]["input"][0]["text"])
        self.assertIn("read-only mode is OFF", turns[1]["input"][0]["text"])
        self.assertTrue(all(t["approvalPolicy"] == "never" for t in turns))
        start, = self.requests("main", "thread/start")
        self.assertEqual((start["sandbox"], start["approvalPolicy"]), ("read-only", "never"))
        resumed, = self.requests("main", "thread/resume")
        self.assertEqual((resumed["sandbox"], resumed["approvalPolicy"]), ("danger-full-access", "never"))
        self.assertEqual([i["type"] for i in turns[-1]["input"]], ["text", "text", "localImage", "localImage"])
        self.assertEqual([Path(i["path"]).name for i in turns[-1]["input"][2:]], ["1.png", "2.png"])
        self.assertEqual(self.requests("main", "turn/steer")[0]["expectedTurnId"], "main-turn-1")
        self.assertEqual(self.requests("main", "turn/interrupt")[0]["turnId"], "main-turn-1")
        self.editor("""
vim.cmd.StriderChat()
local s = state.get_session("main")
wait(function() return s.adapter.thread == "saved" end)
assert(table.concat(vim.api.nvim_buf_get_lines(s.log_buf,0,-1,false)," "):find("restored conversation"))
""")
        self.assertEqual(self.requests("main", "thread/resume")[-1]["threadId"], "saved")

    def test_all_worker_lanes(self):
        self.editor("""
vim.cmd.StriderQ("side question")
vim.cmd.StriderSearch("find assignment")
vim.cmd("1,1StriderPatch change the assignment")
vim.cmd.StriderReview("Review this project")
for _, lane in ipairs({"q","flow","patch","review"}) do idle(lane) end
assert(state.get_session("q").last_summary == "reply from q")
assert(#state.get_session("flow").search_history == 1)
assert(state.get_session("patch").last_summary == "reply from patch")
assert(state.get_session("review").review.items[1].title == "Fixture")
""")
        for lane in ("q", "flow", "review", "patch"):
            start, = self.requests(lane, "thread/start")
            self.assertTrue(start["ephemeral"])
            turn, = self.requests(lane, "turn/start")
            self.assertEqual(start["sandbox"], "danger-full-access" if lane == "patch" else "read-only")
            self.assertEqual(turn["sandboxPolicy"]["type"], "dangerFullAccess" if lane == "patch" else "readOnly")
            self.assertEqual(start["approvalPolicy"], "never")
            self.assertEqual(turn["approvalPolicy"], "never")
            self.assertIn("mode is OFF" if lane == "patch" else "mode is ON", turn["input"][0]["text"])
            if lane == "q":
                self.assertEqual(turn["model"], "fast-fixture")
            if lane == "review":
                self.assertIn("stops", turn["outputSchema"]["properties"])

    def test_approvals_are_bound_to_the_thread_and_turn(self):
        self.editor("""
local requests = require("strider.codex.requests")
local replies = {}
local c = {lane="main", thread="project", turn="t1", read_only=true,
    write=function(_, r) table.insert(replies, r.result) end}
vim.ui.select = function() error("Unattended turns should never prompt for approval") end
local function answer(method, thread, turn)
    requests.answer(c, {id=7, method=method, params={
        threadId=thread, turnId=turn, permissions={network={enabled=true}}}})
    return table.remove(replies)
end
for _, method in ipairs({"item/commandExecution/requestApproval", "item/fileChange/requestApproval"}) do
    c.read_only = true
    assert(answer(method, "project", "t1").decision == "decline")
    c.read_only = false
    assert(answer(method, "project", "t1").decision == "accept")
    assert(answer(method, "another-project", "t1").decision == "decline")
    assert(answer(method, "project", "old-turn").decision == "decline")
end
local grant = "item/permissions/requestApproval"
assert(answer(grant, "project", "t1").permissions.network.enabled)
c.read_only = true
assert(not next(answer(grant, "project", "t1").permissions))
c.turn, c.read_only = nil, false
assert(not next(answer(grant, "project", nil).permissions))
""")

    def test_models_effort_and_streaming_thinking_summary(self):
        self.editor("""
vim.cmd.StriderChat()
local s = state.get_session("main")
wait(function() return s.adapter.thread end)
vim.ui.select = function(rows, _, cb) cb(rows[1]) end
assert(submit("/models"))
idle("main")
assert(s.adapter.model == "fixture-2")
assert(submit("/thinking high"))
idle("main")
assert(s.adapter.effort == "high")
require("strider").cycle_thinking()
wait(function() return s.adapter.effort == "low" end)
assert(submit("THINK"))
wait(function() return s.chat_part and s.chat_part.text == "Inspecting\\nReading" end)
assert(submit("finish thinking"))
idle("main")
local transcript = table.concat(vim.api.nvim_buf_get_lines(s.log_buf, 0, -1, false), "\\n")
assert(select(2, transcript:gsub("Inspecting", "")) == 1)
assert(select(2, transcript:gsub("Reading", "")) == 1)
assert(s.last_summary == "reply from main")
""")
        turn, = self.requests("main", "turn/start")
        self.assertEqual((turn["model"], turn["effort"]), ("fixture-2", "low"))

    def test_switch_rejects_busy_chat_and_keeps_q_followups_on_original_worker(self):
        self.editor("""
mod.setup({pi_cmd={vim.env.TEST_PYTHON, vim.env.STRIDER_ROOT.."/tests/support/fake_pi.py"}})
vim.cmd.StriderQ("original question")
idle("q")
local q = state.get_session("q")
local old = q.job_id
vim.cmd.StriderBackend("pi")
vim.cmd.StriderQ("another question")
idle("q-2")
assert(state.get_session("q-2").backend == "pi")
assert(mod.q_followup("a followup", q.flow_cards[1].id))
idle("q")
assert(q.job_id == old and q.backend == "codex")
vim.cmd.StriderBackend("codex")
vim.cmd.StriderChat()
assert(submit("WAIT"))
local main = state.get_session("main")
wait(function() return main.adapter.turn end)
assert(not submit("/backend pi"))
assert(not main.switching and main.backend == "codex")
vim.cmd.StriderStop()
idle("main")
""")

    def test_dead_worker_releases_pending_turn_and_restarts(self):
        self.editor("""
vim.cmd.StriderChat()
assert(submit("CRASH"))
idle("main")
local s = state.get_session("main")
assert(s.last_error:find("disconnected"))
assert(submit("retry"))
idle("main")
assert(s.last_summary == "reply from main")
""")
