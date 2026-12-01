"""Tests for rich log rendering of tool calls: fenced read/write output,
compact bash/grep/ls/find rows, inline diff rows after edit, and
accent-colored file paths in tool headers.

These exercise the UI surface end-to-end through a real Neovim session
with the fake pi backend. The fake already emits the event shapes these
paths read (result.content[].text for tool output, result.details.diff
for edit), so no fake_pi changes are needed.
"""
import json
import time
import unittest
from pathlib import Path

from tests.support.project_copy import FixtureProject
from tests.support.tmux_nvim import TmuxNvimHarness


class TmuxLogRenderingTests(unittest.TestCase):
    def setUp(self) -> None:
        self.repo_root = Path(__file__).resolve().parents[1]
        self.project_root = self.repo_root / "tests" / "fixtures" / "app"

    def test_reply_gutter_and_markdown_match_after_restore(self) -> None:
        with FixtureProject(self.project_root) as project_root:
            with TmuxNvimHarness(self.repo_root, project_root) as h:
                self.assertTrue(h.lua_bool(r"""(function()
                    local state, ui = require('strider.state'), require('strider.ui')
                    local s = state.ensure_session('main', vim.fn.getcwd())
                    local with_renderer = pcall(vim.cmd, 'packadd render-markdown.nvim')
                    if with_renderer then require('render-markdown').setup({}) end
                    local win = ui.open_log({}, 'main')
                    local body = '## Resume\n\n- `code`\n\n```lua\nvim.cmd.StriderChat()\n```\n\n---'
                    ui.append_block('user','Can I resume?','main')
                    ui.append_block('assistant',body,'main')
                    local function transcript()
                        local rows = vim.api.nvim_buf_get_lines(s.log_buf,0,-1,false)
                        local marks = vim.api.nvim_buf_get_extmarks(s.log_buf,
                            vim.api.nvim_create_namespace('strider-log'),0,-1,{details=true})
                        local signed = {}
                        for _,mark in ipairs(marks) do
                            if mark[4].sign_text then
                                signed[rows[mark[2]+1]] = vim.trim(mark[4].sign_text)
                            end
                        end
                        local text = vim.trim(table.concat(rows,'\n'))
                        assert(text:find(body,1,true) and select(2,text:gsub('%-%-%-','')) == 1)
                        assert(signed['## Resume'] == '•' and signed['› Can I resume?'] == '›')
                        return text
                    end
                    local live = transcript()
                    ui.restore_chat_history(s, {reason='resume', blocks={
                        {role='user',text='Can I resume?'},{role='assistant',text=body}}})
                    assert(transcript() == live and vim.wo[win].signcolumn == 'yes:1')
                    if with_renderer then
                        local renderer = require('render-markdown.state')
                        local normal = vim.api.nvim_create_buf(true,false)
                        vim.bo[normal].filetype = 'markdown'
                        assert(renderer.get(s.log_buf).heading.icons[1] == '')
                        assert(renderer.get(normal).heading.icons[1] ~= '')
                    end
                    return true
                end)()"""))

    def test_activity_keeps_parallel_results_and_reader_opened_folds_in_place(self) -> None:
        with FixtureProject(self.project_root) as project_root:
            with TmuxNvimHarness(self.repo_root, project_root) as h:
                h.ex("StriderChat")
                self.assertEqual(h.expr("mode()"), "i")
                self.assertTrue(h.lua_bool(r"""(function()
                    local ui, stream = require('strider.ui'), require('strider.rpc.chat_stream')
                    local s = require('strider.state').get_session('main')
                    local win = vim.fn.win_findbuf(s.log_buf)[1]
                    local function row(needle)
                        for i, text in ipairs(vim.api.nvim_buf_get_lines(s.log_buf,0,-1,false)) do
                            if text:find(needle,1,true) then return i end
                        end
                    end
                    local function closed(needle)
                        return vim.api.nvim_win_call(win,function() return vim.fn.foldclosed(row(needle)) end)
                    end
                    local function start(name,id,args)
                        ui.start_chat_tool({toolName=name,toolCallId=id,args=args})
                    end
                    local function done(id,text,failed)
                        ui.update_chat_tool({toolCallId=id,result={content={{type='text',text=text}}},isError=failed},true)
                    end
                    stream.delta(s,{type='thinking_delta',contentIndex=0,delta='Looking through the parser.'},ui)
                    assert(vim.wait(500,function() return row('Looking through') end))
                    stream.delta(s,{type='thinking_end',contentIndex=0,content='Looking through the parser.'},ui)
                    assert(closed('Looking through') == row('• Thought'))
                    stream.delta(s,{type='text_delta',contentIndex=1,delta='Checking both inputs.'},ui)
                    assert(vim.wait(500,function() return row('Checking both') end))
                    ui.append_block('steer','Also check empty input.','main')
                    stream.complete(s,{content={{type='thinking',thinking='Looking through the parser.'},
                        {type='text',text='Checking both inputs now.'},{type='toolCall',id='a'}}},ui)
                    assert(row('Checking both inputs now.') < row('Also check empty input.'))
                    start('read','a',{path='a.lua'})
                    start('read','b',{path='b.lua'})
                    done('b','second result')
                    done('a','first result')
                    local head = row('Explored 2 files')
                    assert(closed('first result') == head and row('first result') < row('second result'))
                    vim.api.nvim_win_call(win,function()
                        vim.api.nvim_win_set_cursor(win,{head,0})
                        vim.cmd('normal! za')
                    end)
                    ui.append_block('thinking','Check the other path.','main')
                    start('grep','c',{path='src',pattern='parser'})
                    done('c','one match')
                    assert(closed('first result') == -1 and closed('Check the other path.') > head)
                    start('bash','x',{command='make test'})
                    ui.update_chat_tool({toolCallId='x',partialResult={content={{type='text',
                        text='first progress line\np2\np3\np4\np5\np6\nlatest progress'}}}},false)
                    assert(row('latest progress') and not row('first progress line'))
                    done('x','bad grammar\nCommand exited with code 7',true)
                    start('bash','y',{command='make retry'})
                    done('y','retry passed')
                    ui.append_block('assistant','Both paths are covered.','main')
                    assert(closed('Failed (exit 7)') == -1 and closed('retry passed') == row('• Ran make retry'))
                    assert(require('strider.state').get_session('main').live_block == nil)
                    return true
                end)()"""))
                screen = h.capture_pane()
                self.assertNotIn("Looking through the parser.", screen)
                self.assertNotIn("retry passed", screen)

    def test_edit_tool_emits_inline_diff_rows(self) -> None:
        with FixtureProject(self.project_root) as project_root:
            with TmuxNvimHarness(self.repo_root, project_root) as h:
                h.ex("StriderChat update the fixture app")
                h.ex("StriderChatReadOnly off")
                h.wait_until(lambda: h.current_state()["buf"] == "strider://compose", timeout=3.0)
                h.send("C-s", pause=0.3)
                h.wait_until(
                    lambda: any(line.lstrip().startswith("+") for line in h.log_lines()),
                    timeout=5.0,
                )
                log = "\n".join(h.log_lines())
                self.assertIn("• Edited", log)
                self.assertRegex(log, r"• Edited .+\(\+1 -1\)")
                self.assertNotIn("• Diff", log)
                self.assertNotIn("```diff", log)
                self.assertNotIn("└ edit ", log)
                self.assertIn("-2 │   return <main>Hello from fixture app</main>", log)
                self.assertIn("+2 │   return <main>Loading fixture app</main>", log)
                # Diff lines are indented with 2 spaces under the edit line.
                diff_lines = [
                    line for line in h.log_lines()
                    if line.lstrip().startswith("+") or line.lstrip().startswith("-")
                ]
                self.assertTrue(
                    len(diff_lines) >= 1,
                    f"expected at least one +/- diff line, got log:\n{log}",
                )

    def test_inline_diff_rows_have_line_highlighting_extmarks(self) -> None:
        with FixtureProject(self.project_root) as project_root:
            with TmuxNvimHarness(self.repo_root, project_root) as h:
                h.ex("StriderChat update the fixture app")
                h.ex("StriderChatReadOnly off")
                h.wait_until(lambda: h.current_state()["buf"] == "strider://compose", timeout=3.0)
                h.send("C-s", pause=0.3)
                h.wait_until(
                    lambda: any(line.lstrip().startswith("+") for line in h.log_lines()),
                    timeout=5.0,
                )

                has_diff_hl = h.lua_bool(
                    "(function() "
                    "  local buf = vim.fn.bufnr('strider://log'); "
                    "  if buf <= 0 then return false end; "
                    "  local ns = vim.api.nvim_create_namespace('strider-log'); "
                    "  local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {details=true}); "
                    "  local seen = {}; "
                    "  for _, m in ipairs(marks) do "
                    "    local hl = m[4] and m[4].hl_group or ''; "
                    "    if type(hl) == 'table' then "
                    "      for _, item in ipairs(hl) do seen[item] = true end "
                    "    else "
                    "      seen[hl] = true "
                    "    end "
                    "  end; "
                    "  return seen.StriderLogDiffAdd and seen.StriderLogDiffRemove "
                    "    and seen.StriderLogDiffLineNumber and seen.StriderLogDiffGutter "
                    "end)()"
                )
                self.assertTrue(has_diff_hl, "expected diff line/gutter highlighting extmarks in the log")

                has_tsx_parser = h.lua_bool(
                    "(function() "
                    "  local scratch = vim.api.nvim_create_buf(false, true); "
                    "  vim.api.nvim_buf_set_lines(scratch, 0, -1, false, {'return <main>Hello</main>'}); "
                    "  local ok_parser = pcall(vim.treesitter.get_parser, scratch, 'tsx'); "
                    "  local ok_query, query = pcall(function() return vim.treesitter.query.get('tsx', 'highlights') end); "
                    "  pcall(vim.api.nvim_buf_delete, scratch, { force = true }); "
                    "  return ok_parser and ok_query and query ~= nil "
                    "end)()"
                )
                if not has_tsx_parser:
                    self.skipTest("tsx treesitter parser/query unavailable")

                has_syntax_hl = h.lua_bool(
                    "(function() "
                    "  local buf = vim.fn.bufnr('strider://log'); "
                    "  if buf <= 0 then return false end; "
                    "  local ns = vim.api.nvim_create_namespace('strider-log'); "
                    "  local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {details=true}); "
                    "  for _, m in ipairs(marks) do "
                    "    local hl = m[4] and m[4].hl_group or ''; "
                    "    if type(hl) == 'string' and vim.startswith(hl, '@') then return true end "
                    "  end; "
                    "  return false "
                    "end)()"
                )
                self.assertTrue(has_syntax_hl, "expected treesitter capture extmarks on diff content")

    def test_read_tool_renders_fenced_output(self) -> None:
        with FixtureProject(self.project_root) as project_root:
            with TmuxNvimHarness(self.repo_root, project_root) as h:
                h.ex("StriderChat update the fixture app")
                h.ex("StriderChatReadOnly off")
                h.wait_until(lambda: h.current_state()["buf"] == "strider://compose", timeout=3.0)
                h.send("C-s", pause=0.3)
                h.wait_until(
                    lambda: "• Explored" in "\n".join(h.log_lines()),
                    timeout=5.0,
                )
                h.wait_until(
                    lambda: "Finished a broader work pass" in "\n".join(h.log_lines()),
                    timeout=5.0,
                )
                log = "\n".join(h.log_lines())
                self.assertIn("export function App", log,
                    f"expected read content in log; got:\n{log}")
                self.assertIn("```tsx", log,
                    f"expected tsx-tagged fence open; got:\n{log}")
                self.assertGreaterEqual(log.count("```"), 2,
                    f"expected open+close fence; got:\n{log}")

    def test_codex_style_ellipsis_splits_fenced_output_when_truncated(self) -> None:
        # Direct ui.append_tool_output test: feed a 20-line file so the
        # 5-line Codex-style view keeps the first two and last two lines.
        # The omission marker must sit between fences, never inside one.
        with FixtureProject(self.project_root) as project_root:
            with TmuxNvimHarness(self.repo_root, project_root) as h:
                # Open chat so the log buffer exists.
                h.ex("StriderChat")
                h.wait_until(
                    lambda: h.expr("bufexists('strider://log')") == "1",
                    timeout=3.0,
                )
                # Push a 20-line synthetic "file" through append_tool_output.
                lines_literal = "\\n".join(f"line {i}" for i in range(1, 21))
                h.lua(
                    "(function() "
                    "  require('strider.ui').append_tool_output('"
                    + lines_literal + "', 'lua'); return true end)()"
                )
                log = "\n".join(h.log_lines())
                self.assertIn("… +16 lines", log,
                    f"expected '… +16 lines' marker; got:\n{log}")
                self.assertIn("```lua", log,
                    f"expected fence open; got:\n{log}")
                # First and last lines should appear; middle lines should not.
                self.assertIn("line 1", log)
                self.assertIn("line 2", log)
                self.assertNotIn("line 3\n", log)
                self.assertNotIn("line 18\n", log)
                self.assertIn("line 19", log)
                self.assertIn("line 20", log)
                first_fence = log.find("```lua")
                marker_pos = log.find("… +16 lines")
                second_fence = log.find("```lua", first_fence + len("```lua"))
                self.assertGreater(marker_pos, first_fence,
                    "marker should be after the first fence")
                self.assertGreater(second_fence, marker_pos,
                    "tail block should open a new fence after the marker")

    def test_pi_trailing_sentinel_is_stripped_from_fenced_output(self) -> None:
        # Pi's read tool appends a meta line like
        #   `[24 more lines in file. Use offset=31 to continue.]`
        # when the file is longer than what it read. That line is prose,
        # not code, and landing it inside the fence makes the language
        # parser barf. We strip it before fencing.
        with FixtureProject(self.project_root) as project_root:
            with TmuxNvimHarness(self.repo_root, project_root) as h:
                h.ex("StriderChat")
                h.wait_until(
                    lambda: h.expr("bufexists('strider://log')") == "1",
                    timeout=3.0,
                )
                # Simulate pi's shape: a few lines of code + the trailing
                # sentinel. We expect the sentinel to be dropped.
                synthetic = (
                    "use serde;\\nuse serde_json;\\n"
                    "[24 more lines in file. Use offset=31 to continue.]"
                )
                h.lua(
                    "(function() "
                    "  require('strider.ui').append_tool_output('"
                    + synthetic + "', 'rust'); return true end)()"
                )
                log = "\n".join(h.log_lines())
                self.assertIn("```rust", log)
                self.assertIn("use serde;", log)
                self.assertNotIn("more lines in file", log,
                    f"pi sentinel should be stripped; got:\n{log}")

    def test_compact_tool_output_has_gutter_counts_and_no_fence(self) -> None:
        with FixtureProject(self.project_root) as project_root:
            with TmuxNvimHarness(self.repo_root, project_root) as h:
                h.ex("StriderChat")
                h.wait_until(
                    lambda: h.expr("bufexists('strider://log')") == "1",
                    timeout=3.0,
                )
                output = "lua/strider/ui.lua:1295:function M.append_tool_output()\n" \
                         "lua/strider/rpc.lua:678:ui.append_tool_output(...)"
                h.lua(
                    "(function() "
                    "  require('strider.ui').append_compact_tool_output("
                    + json.dumps(output)
                    + ", { kind = 'grep', count_singular = 'match', count_plural = 'matches' }, 'main'); "
                    "  return true "
                    "end)()"
                )
                log = "\n".join(h.log_lines())
                self.assertIn("2 matches", log)
                self.assertIn("│ lua/strider/ui.lua", log)
                self.assertNotIn("```", log, f"compact output should not use markdown fences; got:\n{log}")

                has_compact_hl = h.lua_bool(
                    "(function() "
                    "  local buf = vim.fn.bufnr('strider://log'); "
                    "  local ns = vim.api.nvim_create_namespace('strider-log'); "
                    "  local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true }); "
                    "  local seen = {}; "
                    "  for _, m in ipairs(marks) do "
                    "    local hl = m[4] and m[4].hl_group or ''; "
                    "    seen[hl] = true "
                    "  end; "
                    "  return seen.StriderLogToolOutputGutter and seen.StriderLogToolOutputMeta "
                    "    and seen.StriderLogToolOutput "
                    "end)()"
                )
                self.assertTrue(has_compact_hl, "expected compact output gutter/body/meta extmarks")

    def test_rpc_routes_grep_output_to_compact_renderer(self) -> None:
        with FixtureProject(self.project_root) as project_root:
            with TmuxNvimHarness(self.repo_root, project_root) as h:
                h.ex("StriderChat show compact tool output")
                h.wait_until(lambda: h.current_state()["buf"] == "strider://compose", timeout=3.0)
                h.send("C-s", pause=0.3)
                h.wait_until(lambda: "2 matches" in "\n".join(h.log_lines()), timeout=5.0)
                log = "\n".join(h.log_lines())
                self.assertIn("• Explored", log)
                self.assertIn('└ grep "fixture" in src', log)
                self.assertIn("2 matches", log)
                self.assertIn("│ # heading-like output", log)
                self.assertIn("│ src/App.tsx:1:export function App() {", log)
                self.assertNotIn("```", log, f"grep output should not use markdown fences; got:\n{log}")

    def test_rpc_tool_headers_include_search_args(self) -> None:
        with FixtureProject(self.project_root) as project_root:
            with TmuxNvimHarness(self.repo_root, project_root) as h:
                h.ex("StriderChat show tool argument headers")
                h.wait_until(lambda: h.current_state()["buf"] == "strider://compose", timeout=3.0)
                h.send("C-s", pause=0.3)
                h.wait_until(
                    lambda: "Finished tool argument header pass" in "\n".join(h.log_lines()),
                    timeout=5.0,
                )
                log = "\n".join(h.log_lines())
                self.assertIn('└ grep "fixture" in src (glob *.tsx, limit 5)', log)
                self.assertIn("└ find *.lua in lua/strider (limit 3)", log)
                self.assertIn("└ ls lua/strider (limit 2)", log)

    def test_strider_vim_tool_logs_intent_without_lua_or_result(self) -> None:
        with FixtureProject(self.project_root) as project_root:
            with TmuxNvimHarness(self.repo_root, project_root) as h:
                h.ex("StriderChat show strider vim tool log")
                h.wait_until(lambda: h.current_state()["buf"] == "strider://compose", timeout=3.0)
                h.send("C-s", pause=0.3)
                h.wait_until(
                    lambda: "Finished Vim tool log pass" in "\n".join(h.log_lines()),
                    timeout=5.0,
                )
                log = "\n".join(h.log_lines())
                self.assertIn("• Vim: inspect current Neovim state", log)
                self.assertNotIn("return { cwd = vim.fn.getcwd()", log)
                self.assertNotIn('"ok":true', log)

    def test_compact_tool_output_uses_codex_style_middle_truncation(self) -> None:
        with FixtureProject(self.project_root) as project_root:
            with TmuxNvimHarness(self.repo_root, project_root) as h:
                h.ex("StriderChat")
                h.wait_until(
                    lambda: h.expr("bufexists('strider://log')") == "1",
                    timeout=3.0,
                )
                output = "\n".join(f"entry {i}" for i in range(1, 21))
                h.lua(
                    "(function() "
                    "  require('strider.ui').append_compact_tool_output("
                    + json.dumps(output)
                    + ", { kind = 'ls', count_singular = 'entry', count_plural = 'entries' }, 'main'); "
                    "  return true "
                    "end)()"
                )
                log = "\n".join(h.log_lines())
                self.assertIn("20 entries", log)
                self.assertIn("… +16 lines", log)
                self.assertIn("│ entry 1", log)
                self.assertIn("│ entry 2", log)
                self.assertNotIn("entry 3\n", log)
                self.assertNotIn("entry 18\n", log)
                self.assertIn("│ entry 19", log)
                self.assertIn("│ entry 20", log)
                self.assertLess(log.find("│ entry 2"), log.find("… +16 lines"))
                self.assertLess(log.find("… +16 lines"), log.find("│ entry 19"))

    def test_compact_tool_output_preserves_markdown_leaders(self) -> None:
        with FixtureProject(self.project_root) as project_root:
            with TmuxNvimHarness(self.repo_root, project_root) as h:
                h.ex("StriderChat")
                h.wait_until(
                    lambda: h.expr("bufexists('strider://log')") == "1",
                    timeout=3.0,
                )
                output = "# heading\n- item\n> quote\n1. ordered\n```md"
                h.lua(
                    "(function() "
                    "  require('strider.ui').append_compact_tool_output("
                    + json.dumps(output)
                    + ", { kind = 'bash' }, 'main'); "
                    "  return true "
                    "end)()"
                )
                log = "\n".join(h.log_lines())
                self.assertIn("│ # heading", log)
                self.assertIn("│ - item", log)
                self.assertIn("│ > quote", log)
                self.assertIn("│ 1. ordered", log)
                self.assertIn("│ ```md", log)
                self.assertNotIn("\\# heading", log)
                self.assertNotIn("\\- item", log)
                self.assertNotRegex(log, r"(?m)^```md")

    def test_tool_header_path_has_extmark(self) -> None:
        with FixtureProject(self.project_root) as project_root:
            with TmuxNvimHarness(self.repo_root, project_root) as h:
                h.ex("StriderChat update the fixture app")
                h.ex("StriderChatReadOnly off")
                h.wait_until(lambda: h.current_state()["buf"] == "strider://compose", timeout=3.0)
                h.send("C-s", pause=0.3)
                h.wait_until(
                    lambda: "• Explored" in "\n".join(h.log_lines()),
                    timeout=5.0,
                )

                has_path_hl = h.lua_bool(
                    "(function() "
                    "  local buf = vim.fn.bufnr('strider://log'); "
                    "  if buf <= 0 then return false end; "
                    "  local ns = vim.api.nvim_create_namespace('strider-log'); "
                    "  local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {details=true}); "
                    "  for _, m in ipairs(marks) do "
                    "    if m[4] and m[4].hl_group == 'StriderLogPath' then return true end "
                    "  end; "
                    "  return false "
                    "end)()"
                )
                self.assertTrue(has_path_hl, "expected StriderLogPath extmark on a tool header")

    def test_log_pin_shows_last_user_message_preview(self) -> None:
        pin_state = (
            "(function() "
            "  local buf = vim.fn.bufnr('strider://log'); "
            "  if buf <= 0 then return {height = 0, lines = {}} end; "
            "  local win = vim.fn.win_findbuf(buf)[1]; "
            "  if not win then return {height = 0, lines = {}} end; "
            "  local pin = vim.w[win].strider_log_pin_win; "
            "  if not pin or not vim.api.nvim_win_is_valid(pin) then return {height = 0, lines = {}} end; "
            "  local pbuf = vim.api.nvim_win_get_buf(pin); "
            "  return {height = vim.api.nvim_win_get_height(pin), lines = vim.api.nvim_buf_get_lines(pbuf, 0, -1, false)} "
            "end)()"
        )

        with FixtureProject(self.project_root) as project_root:
            with TmuxNvimHarness(self.repo_root, project_root) as h:
                message = " ".join(["sticky"] * 60)
                h.lua(
                    "(function() "
                    "  local state = require('strider.state'); "
                    "  local ui = require('strider.ui'); "
                    "  state.ensure_session('main', vim.fn.getcwd()); "
                    "  ui.open_log({}, 'main'); "
                    "  local log_win = vim.fn.win_findbuf(vim.fn.bufnr('strider://log'))[1]; "
                    "  vim.api.nvim_win_set_width(log_win, 28); "
                    "  ui.append_block('user', " + json.dumps(message) + ", 'main'); "
                    "  for i = 1, 80 do ui.append({'assistant ' .. i}, 'main') end; "
                    "  return true "
                    "end)()"
                )
                h.wait_until(lambda: h.json_expr(f"luaeval({json.dumps(pin_state)})")["height"] > 0, timeout=3.0)
                state = h.json_expr(f"luaeval({json.dumps(pin_state)})")
                self.assertLessEqual(state["height"], 5)
                self.assertEqual(state["height"], len(state["lines"]))
                self.assertEqual(state["height"], 5)
                self.assertTrue(state["lines"][0].startswith("› sticky"), state)
                self.assertTrue(state["lines"][-1].endswith("…"), state)

    def test_log_follow_pauses_when_scrolled_up_and_resumes_at_bottom(self) -> None:
        log_at_bottom = (
            "(function() "
            "  local buf = vim.fn.bufnr('strider://log'); "
            "  if buf <= 0 then return false end; "
            "  local win = vim.fn.win_findbuf(buf)[1]; "
            "  if not win then return false end; "
            "  return vim.api.nvim_win_call(win, function() "
            "    return vim.fn.line('w$') >= vim.fn.line('$') "
            "  end) "
            "end)()"
        )
        log_following = (
            "(function() "
            "  local buf = vim.fn.bufnr('strider://log'); "
            "  if buf <= 0 then return false end; "
            "  local win = vim.fn.win_findbuf(buf)[1]; "
            "  if not win then return false end; "
            "  return vim.w[win].strider_log_follow == true "
            "end)()"
        )

        with FixtureProject(self.project_root) as project_root:
            with TmuxNvimHarness(self.repo_root, project_root) as h:
                h.lua(
                    "(function() "
                    "  local state = require('strider.state'); "
                    "  local ui = require('strider.ui'); "
                    "  state.ensure_session('main', vim.fn.getcwd()); "
                    "  ui.open_log({}, 'main'); "
                    "  for i = 1, 80 do ui.append({'initial ' .. i}, 'main') end; "
                    "  return true "
                    "end)()"
                )
                h.wait_until(lambda: h.lua_bool(log_at_bottom), timeout=3.0)

                h.send("g", "g", pause=0.2)
                h.wait_until(lambda: not h.lua_bool(log_at_bottom), timeout=3.0)
                h.wait_until(lambda: not h.lua_bool(log_following), timeout=3.0)

                h.lua("(function() require('strider.ui').append({'after paused'}, 'main'); return true end)()")
                time.sleep(0.2)  # allow the debounced follow-scroll timer to fire
                self.assertIn("after paused", "\n".join(h.log_lines()))
                self.assertFalse(h.lua_bool(log_at_bottom), "paused log window should not jump to the tail")

                h.send("G", pause=0.2)
                h.wait_until(lambda: h.lua_bool(log_at_bottom), timeout=3.0)
                h.wait_until(lambda: h.lua_bool(log_following), timeout=3.0)

                h.lua("(function() require('strider.ui').append({'after relocked'}, 'main'); return true end)()")
                h.wait_until(lambda: h.lua_bool(log_at_bottom), timeout=3.0)
                self.assertIn("after relocked", "\n".join(h.log_lines()))


if __name__ == "__main__":
    unittest.main()
