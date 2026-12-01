"""Exercise cold chat startup through real Neovim and Pi RPC, without a model."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from uuid import uuid4


ROOT = Path(__file__).resolve().parents[1]
SETUP = """
vim.opt.packpath = {vim.env.VIMRUNTIME}
vim.opt.rtp = {vim.env.STRIDER_ROOT, vim.env.VIMRUNTIME}
vim.cmd('runtime plugin/strider.lua')
local cmd = {'pi', '--offline', '--no-extensions', '--no-mcp', '--no-context-files',
             '--no-skills', '--no-prompt-templates', '--session-dir', vim.env.FIXTURES}
if vim.env.EXPLICIT then vim.list_extend(cmd, {'--session', vim.env.EXPLICIT}) end
require('strider').setup({pi_cmd=cmd})
local function log()
  local buf = vim.fn.bufnr('strider://log')
  return buf > 0 and table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\\n') or ''
end
local function rpc(kind, extra)
  local reply
  assert(require('strider.rpc').send_command(kind, extra or {}, 'main', function(e) reply=e end))
  assert(vim.wait(5000, function() return reply end), 'timed out: '..kind..'\\n'..log())
  assert(reply.success, vim.inspect(reply))
  return reply.data
end
local function wait_for(text)
  assert(vim.wait(5000, function() return log():find(text,1,true) end), log())
end
local function contains(text)
  return log():find(text,1,true) ~= nil
end
"""


def fixture(directory, project, label):
    session_id = str(uuid4())
    timestamp = "2026-01-02T00:00:00.000Z"
    entries = [dict(type="session", version=3, id=session_id, cwd=str(project),
                    timestamp=timestamp)]
    for index, (role, parent, text) in enumerate([
        ("user", None, f"Prompt request: {label} question"),
        ("assistant", "1", "abandoned answer"),
        ("assistant", "1", f"{label} answer"),
        ("user", "3", f"Follow-up {label}"),
        ("assistant", "4", f"Final {label}"),
    ], 1):
        content = [{"type": "text", "text": text}]
        if role == "assistant":
            content.insert(0, {"type": "thinking", "thinking": "saved fixture thinking"})
        message = dict(role=role, content=content, timestamp=1)
        if role == "assistant":
            message.update(api="openai-completions", provider="fixture", model="test",
                           stopReason="stop", usage=dict(input=1, output=1, totalTokens=2,
                               cacheRead=0, cacheWrite=0, cost=dict(total=0)))
        entries.append(dict(type="message", id=str(index), parentId=parent, message=message,
                            timestamp=timestamp))
    path = directory / (session_id + ".jsonl")
    path.write_text("".join(json.dumps(e) + "\n" for e in entries))
    return path


@unittest.skipUnless(shutil.which("pi") and shutil.which("nvim"), "requires installed Pi and Neovim")
class ChatRestoreTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.project = self.root / "project"
        self.project.mkdir()
        self.fixtures = self.root / "pi sessions"
        self.fixtures.mkdir()
        self.a = fixture(self.fixtures, self.project, "Alpha")
        self.b = fixture(self.fixtures, self.project, "Beta")
        self.env = dict(PATH=os.environ["PATH"], HOME=os.environ["HOME"],
                        XDG_STATE_HOME=str(self.root / "state"), STRIDER_ROOT=str(ROOT),
                        PI_CODING_AGENT_DIR=str(self.root / "agent"), FIXTURES=str(self.fixtures),
                        ALPHA=str(self.a), BETA=str(self.b), LANG="C.UTF-8")

    def run_editor(self, body, **extra_env):
        script = self.root / "run.lua"
        script.write_text(SETUP + body + "\nvim.cmd('qa!')\n")
        result = subprocess.run(["nvim", "--headless", "-n", "-i", "NONE", "-u", "NONE",
                                 "-l", str(script)], env={**self.env, **extra_env},
                                cwd=self.project, capture_output=True, text=True, timeout=20)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def choose_alpha(self):
        self.run_editor("""
          vim.cmd.StriderResume(vim.env.ALPHA)
          wait_for('Alpha answer')
          assert(not contains('abandoned answer') and contains('saved fixture thinking'))
          assert(not contains('Prompt request:') and contains('› Alpha question'))
        """)

    def test_restored_activity_and_full_tool_output(self):
        entries = [json.loads(line) for line in self.a.read_text().splitlines()]
        parent = entries[-1]["id"]
        assistant = entries[-1]["message"]
        def add(kind, **data):
            nonlocal parent
            ident = str(len(entries))
            entries.append(dict(type=kind, id=ident, parentId=parent, timestamp=entries[0]["timestamp"], **data))
            parent = ident
        def call(name, ident, **args):
            return dict(type="toolCall", id=ident, name=name, arguments=args)
        def result(name, ident, text, failed=False, **details):
            add("message", message=dict(role="toolResult", toolName=name, toolCallId=ident, isError=failed,
                                        content=[dict(type="text", text=text)], timestamp=1, details=details))
        add("message", message={**assistant, "content": [
            dict(type="thinking", redacted=True, thinking="redacted fixture body"),
            dict(type="text", text="Checking both files."), call("read", "a", path="a.lua"),
            call("read", "b", path="b.lua")], "stopReason": "toolUse"})
        result("read", "b", "file missing", True)
        body = "\n".join(["first line"] + [f"retained middle {n}" for n in range(20)] + ["last line"])
        result("read", "a", body)
        add("message", message={**assistant, "content": [call("grep", "g", pattern="parser", path="src"),
            call("bash", "c", command="make check")], "stopReason": "toolUse"})
        result("grep", "g", "parser.lua:5")
        result("bash", "c", "bad grammar\nCommand exited with code 7", True)
        add("message", message={**assistant, "content": [call("bash", "d", command="make retry")], "stopReason": "toolUse"})
        result("bash", "d", "all checks passed")
        add("message", message={**assistant, "content": [call("edit", "p", path="parser.lua"),
            call("write", "t", path="fixture.lua")], "stopReason": "toolUse"})
        patch = "+ 3 " + "x" * 4200 + "\n    ...\n-39 old\n+40 new"
        result("edit", "p", "edited", diff=patch, firstChangedLine=3)
        result("write", "t", "Successfully wrote fixture.lua")
        (self.project / "parser.lua").write_text("return true\n" * 45)
        add("message", message={**assistant, "content": [dict(type="text", text="Ready to ship.")]})
        add("custom", customType="strider-worked", data="Worked for 14s")
        self.a.write_text("".join(json.dumps(entry) + "\n" for entry in entries))
        self.choose_alpha()
        self.run_editor(r"""
          vim.cmd.StriderChat()
          wait_for('Worked for 14s')
          local ui = require('strider.ui')
          local win = ui.open_log({}, 'main')
          local buf = vim.api.nvim_win_get_buf(win)
          local function row(needle)
            for i, line in ipairs(vim.api.nvim_buf_get_lines(buf,0,-1,false)) do
              if line:find(needle,1,true) then return i end
            end
            error(needle..'\n'..log())
          end
          assert(row('Checking both files.') < row('Explored 2 files'))
          assert(row('Explored 2 files') < row('Failed · file missing'))
          assert(row('Failed · file missing') < row('Explored 1 search'))
          assert(vim.fn.foldclosed(row('• Thought')) == row('• Thought'))
          assert(vim.fn.foldclosed(row('Failed (exit 7) · bad grammar')) == -1)
          assert(vim.fn.foldclosed(row('all checks passed')) == row('• Ran make retry'))
          assert(row('Ready to ship.') < row('Worked for 14s'))
          assert(not contains('retained middle 10') and not contains('redacted fixture body'))
          local before = rpc('get_state').messageCount
          local function enter_at(text)
            vim.api.nvim_win_set_cursor(win,{row(text),0})
            vim.api.nvim_feedkeys(vim.keycode('<CR>'),'mx',false)
          end
          enter_at('Edited 2 files (+2 -1 reported)')
          enter_at('parser.lua (+2 -1)')
          enter_at('… load remaining diff')
          wait_for('@@ line 40')
          enter_at('@@ line 40')
          assert(vim.fn.expand('%:t') == 'parser.lua' and vim.fn.line('.') == 40)
          vim.cmd.StriderBack()
          assert(vim.api.nvim_get_current_win() == win and vim.fn.line('.') == row('@@ line 40'))
          local function scratch()
            assert(vim.wait(5000,function() return vim.api.nvim_buf_get_name(0):match('^strider://transcript/') end))
            assert(not vim.bo.modifiable)
            return table.concat(vim.api.nvim_buf_get_lines(0,0,-1,false),'\n')
          end
          vim.api.nvim_win_set_cursor(win,{row('… +18 lines'),0})
          vim.api.nvim_feedkeys(vim.keycode('<CR>'),'mx',false)
          assert(scratch() == vim.env.BODY)
          vim.cmd('normal q')
          vim.cmd.StriderTranscript()
          local full = scratch()
          assert(full:find(vim.env.BODY,1,true) and full:find('make retry',1,true))
          assert(not full:find('abandoned answer',1,true) and not full:find('redacted fixture body',1,true))
          assert(rpc('get_state').messageCount == before)
        """, BODY=body)

    def test_review_is_context_even_when_it_is_the_first_message(self):
        for saved in (False, True):
            with self.subTest(saved=saved):
                if saved:
                    self.choose_alpha()
                self.run_editor("""
                  vim.cmd.StriderChat()
                  local before = rpc('get_state')
                  local state = require('strider.state')
                  state.ensure_session('review', vim.fn.getcwd()).review = {
                    summary='Draft', comments={}, items={}, pending_comments={'src/a.lua:5', 'Check the return value'}
                  }
                  assert(require('strider').forward_review_summary('Edited summary'))
                  assert(vim.wait(5000, require('strider.review').summary_forwarded), log())
                  wait_for('Edited summary')
                  local after = rpc('get_state')
                  assert(before.sessionFile == after.sessionFile and not after.isStreaming)
                  local msgs = rpc('get_messages').messages
                  local note = msgs[#msgs]
                  assert(note.role == 'custom' and note.content:find('Check the return value', 1, true), vim.inspect(note))
                  rpc('prompt', {message='/strider_review_summary '..vim.json.encode({id=note.details.id, text=note.content})})
                  assert(#rpc('get_messages').messages == #msgs)
                  assert(not log():match('Edited summary.*Edited summary'), log())
                """)
                self.run_editor("""
                  vim.cmd.StriderChat()
                  wait_for('Review summary')
                  assert(contains('Edited summary') and contains('Check the return value'))
                  local msgs = rpc('get_messages').messages
                  assert(msgs[#msgs].role == 'custom' and not rpc('get_state').isStreaming)
                """)

    @unittest.skipIf(os.geteuid() == 0, "root can write read-only session files")
    def test_review_can_retry_a_failed_disk_append(self):
        self.choose_alpha()
        self.run_editor("""
          vim.cmd.StriderChat()
          wait_for('Alpha answer')
          local state = require('strider.state')
          state.ensure_session('review', vim.fn.getcwd()).review = {comments={}, items={}}
          assert(vim.uv.fs_chmod(vim.env.ALPHA, 256))
          local strider = require('strider')
          assert(strider.forward_review_summary('Retry this note'))
          wait_for('EACCES')
          assert(not require('strider.review').summary_forwarded())
          assert(vim.uv.fs_chmod(vim.env.ALPHA, 384))
          assert(strider.forward_review_summary('Retry this note'))
          assert(vim.wait(5000, require('strider.review').summary_forwarded), log())
          assert(contains('Alpha answer') and contains('Retry this note'))
          assert(not log():match('Retry this note.*Retry this note'), log())
        """)
        self.run_editor("""
          vim.cmd.StriderChat()
          wait_for('Retry this note')
          assert(contains('Alpha answer') and not log():match('Retry this note.*Retry this note'))
        """)

    def test_picker_labels_show_the_question_or_explicit_name(self):
        entries = [json.loads(line) for line in self.a.read_text().splitlines()]
        entries[1]['message']['content'][0]['text'] = (
            "Prompt request: Read-only chat mode is enabled.\nDo not create, edit, delete, rename, move, format, "
            "or otherwise modify files or project state.\nDo not run commands that mutate the working tree or project state.\n"
            "You may inspect files, run read-only commands, explain findings, and propose changes, but do not apply them.\n"
            "If changes are required, describe them and ask the user to disable Strider chat read-only mode.\n\nUser request:\nWhich branch is active?")
        self.a.write_text("".join(json.dumps(e) + "\n" for e in entries))
        with self.b.open("a") as out:
            out.write(json.dumps(dict(type="session_info", id="6", parentId="5", name="Named conversation",
                                      timestamp="2026-01-02T00:01:00.000Z")) + "\n")
        self.run_editor("""
          vim.cmd.StriderChat()
          local labels
          vim.ui.select = function(items, opts, choose)
            labels = vim.inspect(items)
            choose(nil)
          end
          rpc('prompt', {message='/sessions'})
          assert(vim.wait(3000, function() return labels end))
          assert(labels:find('Which branch is active?',1,true) and labels:find('Named conversation',1,true), labels)
          assert(not labels:find('Read-only',1,true) and not labels:find('Prompt request:',1,true))
        """)

    def test_cold_open_switch_and_start_fresh(self):
        self.choose_alpha()
        self.run_editor("""
          vim.cmd.StriderChat()
          wait_for('Alpha answer')
          assert(rpc('get_state').sessionFile == vim.env.ALPHA)
          vim.cmd.StriderResume(vim.env.BETA)
          wait_for('Beta answer')
          assert(not contains('Alpha answer'))
        """)
        self.run_editor("""
          vim.cmd.StriderChat()
          wait_for('Beta answer')
          rpc('new_session')
          wait_for('New session')
          assert(not contains('Beta answer'))
        """)
        self.run_editor("""
          vim.cmd.StriderChat()
          assert(rpc('get_state').messageCount == 0)
          assert(not contains('Alpha answer') and not contains('Beta answer'))
        """)

    def test_switch_backend_carries_the_active_branch_and_remembers_it(self):
        entries = [json.loads(line) for line in self.a.read_text().splitlines()]
        entries[1]["message"]["content"].append({"type": "image", "mimeType": "image/png", "data": "aW1hZ2U="})
        self.a.write_text("".join(json.dumps(e) + "\n" for e in entries))
        self.choose_alpha()
        driver = """
          require("strider").setup({codex_cmd={"python3",vim.env.STRIDER_ROOT.."/tests/support/fake_codex.py"}})
          local state, ui = require("strider.state"), require("strider.ui")
          local submit
          local open = ui.open_chat_split
          ui.open_chat_split = function(cb) submit=cb; return open(cb) end
        """
        self.run_editor(driver + """
          vim.cmd.StriderChat()
          wait_for("Alpha answer")
          local s = state.get_session("main")
          local original = s.job_id
          local function settled() assert(vim.wait(6000, function() return not s.switching end), log()) end
          vim.ui.select = function(rows, opts, cb)
            assert(rows[1].label == "Pi (current)" and rows[2].name == "claude" and rows[3].name == "codex")
            cb(nil)
          end
          assert(submit("/backends"))
          assert(s.job_id==original)
          vim.cmd.StriderChatReadOnly("off")
          ui.prefill_compose("unsent follow-up")
          vim.fn.writefile({}, "reject-import")
          vim.cmd.StriderBackend("codex")
          settled()
          assert(s.backend=="pi" and s.job_id==original and contains("Alpha answer"), log())
          assert(rpc("get_state").sessionFile == vim.env.ALPHA)
          vim.fn.delete("reject-import")
          assert(submit("/backends codex"))
          settled()
          assert(s.backend=="codex" and not s.chat_read_only and contains("Alpha answer"), log())
          assert(vim.api.nvim_buf_get_lines(s.compose_buf, 0, -1, false)[1]=="unsent follow-up")
          assert(not contains("abandoned answer"))
          assert(submit("Codex followup"))
          assert(vim.wait(5000, function() return not s.pending_request end))
          assert(s.last_summary == "reply from main")
          vim.cmd.StriderBackend("pi")
          settled()
          assert(s.backend=="pi" and contains("Alpha answer") and contains("Codex followup"), log())
          local rows = rpc("get_messages").messages
          assert(rows[1].role == "user" and rows[1].content[2].data == "aW1hZ2U=")
          assert(rows[#rows].content[1].text == "reply from main", vim.inspect(rows[#rows]))
          assert(rpc("get_state").sessionFile ~= vim.env.ALPHA)
          vim.cmd.StriderBackend("codex")
          settled()
        """)
        injected = [r["params"]["items"] for r in map(json.loads, (self.project / "wire-main").read_text().splitlines())
                    if r["method"] == "thread/inject_items"]
        self.assertEqual(injected[-1][0]["content"][1]["image_url"], "data:image/png;base64,aW1hZ2U=")
        self.assertEqual(sum(p.get("text") == "Alpha answer" for m in injected[-1] for p in m["content"]), 1)
        self.run_editor(driver + """
          vim.cmd.StriderChat()
          wait_for("Codex followup")
          assert(state.get_session("main").backend=="codex" and contains("Alpha answer"))
          assert(contains("reply from main") and not contains("abandoned answer"))
        """)

    def test_tree_and_fork_show_only_the_active_branch(self):
        self.choose_alpha()
        self.run_editor("""
          vim.cmd.StriderChat()
          wait_for('Final Alpha')
          vim.ui.select = function(items, opts, choose)
            for _, item in ipairs(items) do
              if item.label:find('Follow-up Alpha', 1, true) then choose(item); return end
            end
            error('Missing tree target')
          end
          rpc('prompt', {message='/tree'})
          assert(vim.wait(5000, function() return not contains('Final Alpha') end))
          assert(contains('Alpha answer') and not contains('abandoned answer'))
        """)
        self.run_editor("""
          vim.cmd.StriderChat()
          wait_for('Alpha answer')
          assert(rpc('get_state').sessionFile == vim.env.ALPHA)
          assert(not contains('Final Alpha') and not contains('abandoned answer'))
          local data = rpc('fork', {entryId='4'})
          assert(not data.cancelled)
          wait_for('Forked session')
          assert(rpc('get_state').sessionFile ~= vim.env.ALPHA)
          assert(contains('Alpha answer') and not contains('Final Alpha'))
        """)
        self.run_editor("""
          vim.cmd.StriderChat()
          wait_for('Alpha answer')
          assert(rpc('get_state').sessionFile ~= vim.env.ALPHA)
          assert(not contains('Final Alpha') and not contains('abandoned answer'))
        """)

    def test_overrides_side_lanes_and_stale_bookmarks(self):
        self.choose_alpha()
        self.run_editor("""
          vim.cmd.StriderChat()
          wait_for('Beta answer')
        """, EXPLICIT=str(self.b))
        self.run_editor("""
          local transport = require('strider.rpc')
          assert(transport.start('review', vim.fn.getcwd()))
          assert(transport.send_command('get_state', {}, 'review', function(e)
            assert(e.data.sessionFile ~= vim.env.ALPHA)
            vim.g.side_ready = true
          end))
          assert(vim.wait(5000, function() return vim.g.side_ready end))
          vim.cmd.StriderChat()
          wait_for('Alpha answer')
        """)
        self.a.unlink()
        self.run_editor("""
          vim.cmd.StriderChat()
          assert(rpc('get_state').messageCount == 0)
          assert(not contains('Alpha answer'))
        """)

    def test_project_change_and_immediate_input(self):
        self.choose_alpha()
        (self.project / "other").mkdir()
        self.run_editor("""
          vim.cmd.StriderChat()
          -- A local user echo can arrive before Pi finishes starting.
          require('strider.ui').append_block('user', 'already typed', 'main')
          wait_for('Alpha answer')
          assert(log():find('Alpha answer',1,true) < log():find('already typed',1,true))
          assert(require('strider.state').get_session().last_user_message.text == 'already typed')
          vim.cmd('cd other')
          vim.cmd.StriderChat()
          assert(rpc('get_state').messageCount == 0)
          assert(not contains('Alpha answer') and not contains('already typed'))
          vim.cmd('cd ..')
          vim.cmd.StriderChat()
          wait_for('Alpha answer')
        """)

    def test_second_editor_keeps_its_own_conversation(self):
        self.choose_alpha()
        holder = self.root / "hold.lua"
        ready = self.root / "ready"
        done = self.root / "done"
        holder.write_text(SETUP + """
          vim.cmd.StriderChat()
          wait_for('Alpha answer')
          vim.fn.writefile({},vim.env.READY)
          assert(vim.wait(10000,function() return vim.fn.filereadable(vim.env.DONE)==1 end))
          vim.cmd('qa!')
        """)
        env = {**self.env, "READY": str(ready), "DONE": str(done)}
        with subprocess.Popen(["nvim", "--headless", "-u", "NONE", "-i", "NONE", "-l", str(holder)],
                              cwd=self.project, env=env, stderr=subprocess.PIPE, text=True) as proc:
            try:
                self.run_editor("""
                  assert(vim.wait(5000,function() return vim.fn.filereadable(vim.env.READY)==1 end))
                  vim.cmd.StriderChat()
                  assert(rpc('get_state').messageCount==0)
                  vim.cmd.StriderResume(vim.env.BETA)
                  wait_for('Beta answer')
                """, READY=str(ready))
            finally:
                done.touch()
                _, err = proc.communicate(timeout=10)
            self.assertEqual(proc.returncode, 0, err)
        self.run_editor("vim.cmd.StriderChat(); wait_for('Alpha answer')")
