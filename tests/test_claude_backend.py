"""Exercise Claude's stream-json adapter through the public Neovim commands."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SETUP = r'''
vim.opt.rtp:prepend(vim.env.STRIDER_ROOT)
vim.cmd("runtime plugin/strider.lua")
local mod, state, rpc, ui = require("strider"), require("strider.state"), require("strider.rpc"), require("strider.ui")
mod.setup({ backend = "claude", pi_cmd = {"pi-must-never-run"}, claude_cmd = {
    vim.env.TEST_PYTHON, vim.env.STRIDER_ROOT .. "/tests/support/fake_claude.py"}, rex_status = false })
local function wait(fn)
    assert(vim.wait(6000, fn), vim.api.nvim_exec2("messages", {output=true}).output)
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
'''


@unittest.skipUnless(shutil.which("nvim"), "requires Neovim")
class ClaudeBackendTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.work = Path(temp.name).resolve()
        (self.work / "sample.py").write_text("x = 3\n")

    def editor(self, script):
        source = self.work / "test.lua"
        source.write_text(SETUP + script)
        env = dict(os.environ, STRIDER_ROOT=str(ROOT), TEST_PYTHON=sys.executable,
                   CLAUDE_CONFIG_DIR=str(self.work / "claude"), XDG_STATE_HOME=str(self.work / "state"))
        proc = subprocess.run(["nvim", "--headless", "-n", "-i", "NONE", "-u", "NONE", "-l", str(source)],
                              cwd=self.work, capture_output=True, text=True, timeout=25, env=env)
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)

    def packets(self, lane="main"):
        return [json.loads(line) for line in (self.work / ("wire-" + lane)).read_text().splitlines()]

    def test_chat_streaming_tools_images_stop_resume_and_new(self):
        self.editor(r'''
vim.cmd.StriderChat()
assert(submit("THINK TOOLS")); idle("main")
local s = state.get_session("main")
assert(s.last_summary == "reply from main")
local transcript = table.concat(vim.api.nvim_buf_get_lines(s.log_buf,0,-1,false),"\n")
assert(select(2, transcript:gsub("Inspecting fixture", "")) == 1, transcript)
assert(select(2, transcript:gsub("reply from main", "")) == 1, transcript)
assert(submit("WAIT"))
wait(function() return s.adapter.busy and not s.adapter.startup end)
assert(submit("queued followup"))
vim.cmd.StriderStop(); idle("main")
assert(s.last_error == "Turn aborted")
vim.cmd.StriderChatReadOnly("off")
assert(submit("hello")); idle("main")
vim.fn.writefile({s.adapter.thread}, "saved-id")
''')
        packets = self.packets()
        modes = [p["request"]["mode"] for p in packets if p.get("request", {}).get("subtype") == "set_permission_mode"]
        self.assertEqual(modes, ["plan", "plan", "acceptEdits"])
        self.assertFalse(any("queued followup" in json.dumps(p) for p in packets))
        self.editor(r'''
vim.cmd.StriderChat()
local s = state.get_session("main")
wait(function() return not s.adapter.startup end)
assert(s.adapter.thread == vim.fn.readfile("saved-id")[1])
assert(table.concat(vim.api.nvim_buf_get_lines(s.log_buf,0,-1,false)," "):find("reply from main"))
assert(submit("/new")); idle("main")
assert(s.adapter.thread ~= vim.fn.readfile("saved-id")[1])
vim.cmd.StriderResume(vim.fn.readfile("saved-id")[1]); idle("main")
assert(s.adapter.thread == vim.fn.readfile("saved-id")[1])
''')

    def test_worker_lanes_and_review_schema(self):
        self.editor(r'''
vim.cmd.StriderQ("side question")
vim.cmd.StriderSearch("find assignment")
vim.cmd("1,1StriderPatch change the assignment")
vim.cmd.StriderReview("Review this project")
for _, lane in ipairs({"q", "flow", "patch", "review"}) do idle(lane) end
assert(state.get_session("q").last_summary == "reply from q")
assert(#state.get_session("flow").search_history == 1)
assert(state.get_session("patch").last_summary == "reply from patch")
assert(state.get_session("review").review.items[1].title == "Fixture")
''')
        for lane in ("q", "flow", "patch", "review"):
            modes = [p["request"]["mode"] for p in self.packets(lane)
                     if p.get("request", {}).get("subtype") == "set_permission_mode"]
            self.assertTrue(modes)
            self.assertTrue(all(m == ("acceptEdits" if lane == "patch" else "plan") for m in modes))
            launches = [json.loads(line) for line in (self.work / ("launches-" + lane)).read_text().splitlines()]
            self.assertTrue(all("--no-session-persistence" in args for args in launches))
            if lane == "review":
                self.assertTrue(any("--json-schema" in args for args in launches))

    def test_models_effort_compact_errors_and_crashes(self):
        self.editor(r'''
vim.cmd.StriderChat()
local s = state.get_session("main")
wait(function() return not s.adapter.startup end)
vim.ui.select = function(rows, _, cb) cb(rows[#rows]) end
assert(submit("/models")); idle("main"); assert(s.adapter.model == "fixture-2")
assert(submit("/thinking high")); idle("main"); assert(s.adapter.effort == "high")
assert(submit("hello")); idle("main")
assert(submit("/compact")); idle("main")
assert(submit("ERROR")); idle("main"); assert(s.last_error:find("provider rejected"))
assert(submit("RESULT_ERROR")); idle("main"); assert(s.last_error:find("Fixture result failure"))
assert(submit("CRASH")); idle("main"); wait(function() return not s.job_id end)
assert(s.last_error:find("disconnected"))
assert(submit("retry")); idle("main"); assert(s.last_summary == "reply from main")
''')

    def test_background_server_does_not_block_chat_commands_or_stop(self):
        self.editor(r'''
vim.cmd.StriderChat()
local s = state.get_session("main")
assert(submit("BACKGROUND")); idle("main")
assert(not s.adapter.busy)
local job, thread = s.job_id, s.adapter.thread
assert(submit("/models")); idle("main")
assert(submit("followup")); idle("main")
assert(submit("WAIT_AFTER_BACKGROUND"))
wait(function() return s.adapter.last_text == "Waiting after the old background task completed" end)
assert(s.adapter.busy and state.peek_pending_request("main"), "Old task completion must not settle the new turn")
vim.cmd.StriderStop(); idle("main")
assert(s.last_error == "Turn aborted")
assert(submit("continue after stop")); idle("main")
assert(s.job_id == job and s.adapter.thread == thread, "Keep the Claude process and conversation alive")
assert(vim.fn.jobwait({job}, 0)[1] == -1)
assert(s.last_summary == "reply from main")
''')

    def test_queued_followup_runs_without_waiting_for_background_server(self):
        self.editor(r'''
vim.fn.writefile({}, "hold-background-result")
vim.cmd.StriderChat()
local s = state.get_session("main")
assert(submit("BACKGROUND"))
wait(function() return s.adapter.last_text == "reply from main" end)
assert(state.peek_pending_request("main"))
assert(submit("followup"))
vim.fn.delete("hold-background-result")
idle("main")
assert(s.last_summary == "reply from main")
''')
        users = [p for p in self.packets() if p["type"] == "user"]
        self.assertEqual(len(users), 2)
        self.assertIn("followup", json.dumps(users[-1]))

    def test_readonly_hooks_and_stale_permission_requests(self):
        self.editor(r'''
local protocol = require("strider.claude.protocol")
local replies = {}
local c = {lane="main", busy=true, read_only=true, generation=1,
    write=function(_,packet) table.insert(replies,packet.response.response) end}
local function hook(name)
    protocol.answer(c,{request_id="x",request={subtype="hook_callback",callback_id="strider_permissions",input={tool_name=name}}})
    return table.remove(replies).hookSpecificOutput.permissionDecision
end
assert(hook("Read")=="allow")
for _, name in ipairs({"Write","Edit","Bash","Agent","mcp__anything"}) do assert(hook(name)=="deny") end
c.read_only=false; assert(hook("Write")=="allow")
c.busy=false; assert(hook("Write")=="deny")
c.busy=true; c.aborted=true; assert(hook("Write")=="deny")
c.aborted=false
local answer
vim.ui.select=function(_,_,cb) answer=cb end
protocol.answer(c,{request_id="question",request={subtype="can_use_tool",tool_name="AskUserQuestion",
    input={questions={{question="Choose?",options={{label="Yes"}}}}}}})
assert(answer and c.permissions.question)
protocol.cancel(c,"question")
answer({label="Yes"})
assert(#replies==0,"Cancelled question must not reply")
''')

    def test_stop_during_initialization_and_failed_restart(self):
        self.editor(r'''
vim.fn.writefile({}, "delay-initialize")
vim.cmd.StriderChat()
assert(submit("cancel before starting"))
vim.cmd.StriderStop(); idle("main")
local s=state.get_session("main")
assert(s.last_error == "Turn aborted")
vim.fn.delete("delay-initialize")
assert(submit("hello")); idle("main")
vim.fn.writefile({}, "reject-initialize")
assert(submit("/new")); idle("main")
wait(function() return not s.job_id end)
vim.fn.delete("reject-initialize")
assert(submit("retry")); idle("main")
assert(s.last_summary == "reply from main")
''')
        users = [p for p in self.packets() if p["type"] == "user"]
        self.assertFalse(any("cancel before starting" in json.dumps(p) for p in users))

    def test_switch_roundtrip_images_and_failed_destination(self):
        self.editor(r'''
mod.setup({codex_cmd={vim.env.TEST_PYTHON,vim.env.STRIDER_ROOT.."/tests/support/fake_codex.py"}})
vim.cmd.StriderChat()
local s=state.get_session("main")
assert(submit("THINK TOOLS")); idle("main")
state.set_pending_request("prompt",{},"main")
rpc.send_command("prompt",{message="image question",images={{mimeType="image/png",data="aW1hZ2U="}}},"main")
idle("main")
local function switched() wait(function() return not s.switching end) end
vim.cmd.StriderBackend("codex"); switched(); assert(s.backend=="codex")
local old=s.job_id
vim.fn.writefile({},"reject-initialize")
vim.cmd.StriderBackend("claude"); switched()
assert(s.backend=="codex" and s.job_id==old)
vim.fn.delete("reject-initialize")
vim.cmd.StriderBackend("claude"); switched(); assert(s.backend=="claude")
assert(submit("continue inherited chat")); idle("main")
local rows=require("strider.claude.sessions").export(s.adapter)
assert(rows[#rows].content[1].text=="reply from main")
local count=0
for _,row in ipairs(rows) do for _,part in ipairs(row.content) do
    if part.text=="image question" then count=count+1 end
end end
assert(count==1,vim.inspect(rows))
vim.fn.writefile({s.adapter.thread},"saved-id")
''')
        self.editor(r'''
vim.cmd.StriderChat()
local s=state.get_session("main")
wait(function() return not s.adapter.startup end)
assert(s.adapter.thread==vim.fn.readfile("saved-id")[1])
assert(s.adapter.handoff_sent)
local rows=require("strider.claude.sessions").export(s.adapter)
assert(rows[#rows-1].content[1].text=="continue inherited chat")
assert(submit("second followup")); idle("main")
''')
        packets = self.packets()
        users = [p for p in packets if p.get("type") == "user"]
        inherited = next(p for p in users if "continue inherited chat" in json.dumps(p))
        parts = inherited["message"]["content"]
        self.assertTrue(any(p.get("source", {}).get("data") == "aW1hZ2U=" for p in parts))
        self.assertNotIn("Strider conversation carried", json.dumps(users[-1]))

    def test_review_notes_survive_restart_without_running_a_turn(self):
        self.editor(r'''
vim.cmd.StriderChat()
local s=state.get_session("main")
wait(function() return not s.adapter.startup end)
local replied
rpc.send_command("prompt",{message='/strider_review_summary {"id":"test-note","text":"Inspect the assignment later."}'},"main",
    function(e) assert(e.success); replied=true end)
wait(function() return replied end)
assert(not s.adapter.busy)
assert(#require("strider.claude.notes").pending(s.adapter)==1)
vim.fn.writefile({s.adapter.thread},"saved-id")
''')
        self.assertFalse(any(p["type"] == "user" for p in self.packets()))
        self.editor(r'''
vim.cmd.StriderChat()
local s=state.get_session("main")
wait(function() return not s.adapter.startup end)
assert(s.adapter.thread==vim.fn.readfile("saved-id")[1])
assert(submit("continue")); idle("main")
assert(#require("strider.claude.notes").pending(s.adapter)==0)
assert(submit("next")); idle("main")
''')
        users = [p for p in self.packets() if p["type"] == "user"]
        self.assertIn("Inspect the assignment later.", json.dumps(users[0]))
        self.assertNotIn("Inspect the assignment later.", json.dumps(users[1]))

    def test_review_followup_preserves_context_when_schema_changes(self):
        self.editor(r'''
vim.cmd.StriderReview("Review this project"); idle("review")
local s=state.get_session("review")
assert(s.adapter.schema)
state.set_pending_request("review",{},"review")
rpc.send_command("prompt",{message="/review explain the stop"},"review")
idle("review")
assert(not s.adapter.schema)
assert(s.last_summary=="reply from review")
''')
        users = [p for p in self.packets("review") if p["type"] == "user"]
        self.assertIn("Review this project", json.dumps(users[-1]))
        self.assertIn("explain the stop", json.dumps(users[-1]))
