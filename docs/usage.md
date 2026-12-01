# Usage

This page keeps the command-level detail that does not need to live in the
README.

## Commands

| Command | What it does |
|---|---|
| `:StriderSearch {prompt}` | Structured code search with picker and quickfix output |
| `:StriderSearches` | Reopen recent search result sets |
| `:StriderLogFlow` | Toggle the search/flow log |
| `:StriderLogQ` | Toggle the latest StriderQ worker log |
| `:StriderLogPatch` | Toggle the dedicated patch worker log |
| `:StriderReview [prompt]` | Open the review popup; submit to start a dedicated review-lane walkthrough or ask about the current stop |
| `:StriderLogReview` | Toggle the dedicated review log |
| `:'<,'>StriderReview [prompt]` | Open the review popup scoped to the selected range |
| `:StriderNext` / `:StriderPrev` | Walk review stops; `:StriderNext!` accepts the current stop first |
| `:StriderReviewItems` | Pick any stop from the plan |
| `:StriderReviewSummary` | Reopen the completed review summary editor and forward it to main chat |
| `:StriderComment {text}` | Comment on the current stop |
| `:'<,'>StriderComment {text}` | Comment on a visual sub-range |
| `:StriderComments` | Browse recorded review comments |
| `:StriderPatch [prompt]` | Open the patch popup for the current review item |
| `:'<,'>StriderPatch [prompt]` | Open the patch popup for a visual selection |
| `:StriderQ [--fast\|--deep] [prompt]` | Open the StriderQ popup; choose fast/deep before submitting |
| `:StriderQ! [--fast\|--deep] [prompt]` | Same as `:StriderQ`; kept for muscle memory |
| `:'<,'>StriderQ [--fast\|--deep] [prompt]` | Open the StriderQ popup with a selection-scoped Q-worker question |
| `:StriderQs` | Pick a StriderQ answer and open it in a normal split |
| `:StriderQLatest` | Open the newest StriderQ answer directly in a normal split |
| `:StriderPatches` | Pick a patch summary and open it in a normal split |
| `:StriderPatchLatest` | Open the newest patch summary directly in a normal split |
| `:StriderCards` | Pick an existing named Chat/Q/Patch surface with telescope/fzf fallback |
| `:StriderCardsClear[!]` | Dismiss completed surfaces; `!` also dismisses running surfaces |
| `:StriderChat` | Toggle the chat log + compose split; closing hides the split surfaces |
| `:[range]StriderChat [prompt]` | Open chat with the compose buffer prefilled from the range/prompt |
| `:StriderChatReadOnly [on\|off\|toggle]` | Toggle chat read-only prompting plus edit/write tool blocking; compose shows an `RO` badge |
| `:StriderStop` | Abort the current main-lane turn |
| `:StriderStopFlow` | Abort active Q/Search/Patch worker turns |
| `:StriderStatus` | Open the current lane/status/control summary |
| `:StriderSessions` | Browse saved sessions on the selected backend for this project |
| `:StriderResume [id-or-path]` | Resume a saved session on the selected backend |
| `:StriderRetry` | Re-dispatch a stalled plan turn |

`:StriderSearch`, `:StriderReview`, `:StriderPatch`, `:StriderQ`,
`:StriderComment`, and the end-of-review summary confirmation use floating
editors. Submit with `<C-s>`, cancel with `<Esc><Esc>`. When starting a new
`:StriderReview`, press `<C-g>c` in the review editor to toggle between a fresh
review context and copying the current main chat transcript as background.

`:StriderChat` keeps persistent main log and compose buffers, shown as a
right-side split log/compose stack. Toggling it closed hides those surfaces; if
chat was the only visible normal window, Strider leaves you in a new empty
buffer. Use `:StriderChatReadOnly` (or `gR` in normal mode / `<C-g>r` in insert
mode inside `strider://compose`) to toggle chat read-only mode; the compose
winbar shows `RO` while enabled. The mode is mirrored into pi so edit
and write tool calls are blocked immediately, including later tool attempts in
an already-running chat turn. Hidden chat, Q, and patch records stay available
through `:StriderCards`; patch summaries stay in the background until you pull
them up.
`:StriderQ`, `:StriderSearch`, and `:StriderPatch` run on separate flow-worker
processes, so Q and patch can proceed independently of each other and main chat.
Each new StriderQ answer gets its own Q worker process. Search transcript lives
in `:StriderLogFlow`, the latest Q worker in `:StriderLogQ`, and patch in
`:StriderLogPatch`. `:StriderQ` records answers without opening a card or split;
completion leaves a low-disruption cue, and `:StriderQs` opens a picker for
ready/running Q answers. Selecting a Q opens its answer in a normal split.
`:StriderPatch` records a patch summary without opening a card or split;
`:StriderPatches` and `:StriderPatchLatest` open patch summaries in normal
splits. Use `q` to close those splits, `d` to dismiss the record, `o` to open
its worker log, or `[c`/`]c` to move between records in that lane. Reasoning,
tool calls, and full tool output remain in the operation's log. When flow-worker
operations finish, Strider always leaves a bottom-left green-dot completion cue;
if that worker's log is hidden, it also sends a notification.
`:StriderStopFlow` aborts active flow-worker turns. `:StriderReview` runs on a
dedicated review lane whose transcript lives in `:StriderLogReview`; that review
log is manual/diagnostic and does not open on review start or review end.

## Chat Compose

Type into the `:StriderChat` compose split. Leading `/` routes to pi
extensions instead of the model. Beyond Strider's own `/prompt`, `/review`,
and related commands, compose supports:

- `/backends` - pick the backend for this project and continue the current chat. `/backend pi`, `/backend codex`, and `/backend claude` switch directly.
- `/models [filter]` - fuzzy-pick a model via telescope/fzf
- `/tree` - jump to any previous user message in the session tree
- `/thinking [level]` - cycle or set the reasoning level
  (`off`/`minimal`/`low`/`medium`/`high`/`xhigh`); also bound to `<S-Tab>`
- `/compact [instructions]` - manually compact context
- `/new` - start a fresh session
- `/fork [entryId]` - fork the session from a conversation point
- `/export [path]` - export session to HTML
- `/sessions` - browse saved sessions for the current project/session directory
- `/resume [id-or-path]` - browse sessions or resume by id prefix/path
- `/switch_session <id-or-path>` - explicit alias for `/resume <id-or-path>`

Some pi TUI commands (`/session`, `/copy`, `/share`, `/hotkeys`,
`/changelog`, `/settings`) have no RPC equivalent and are not available in
Strider.

Compose clears on successful send and survives across turns. Empty compose
ghost text and the winbar distinguish `<C-s>` sending a new prompt from `<C-s>`
sending a steer while a turn is in flight; clarify answers use the same send key
with their own hint. Commands that use dedicated RPC messages, such as
`/compact`, `/new`, and `/export`, also set the main lane busy and show
`Working` in the compose and log winbars until pi replies. Sending while a reply
is streaming steers the running turn via pi's `steer` command. Slash commands
are rejected mid-turn. In logs, normal prompts start with `›`, steers start with
`»`, and Q follow-ups start with `↳` so their markers are visually distinct.

### Paste a Scrawl recording from a Mac over Rex

Run `./install.sh --rex-only` from the `ai_dotfiles` checkout on the Mac and
on the host running Neovim. The installer loads the Rex clipboard action on
both machines and binds **Cmd-Shift-V** on the Mac. The transfer uses the Rex
connection to the focused pane. [Rex setup](https://github.com/sstadick/ai_dotfiles/tree/main/rex)

1. Finish a recording in Kit Langton’s Scrawl and use its **Copy** action.
2. Focus the remote Strider composer in insert mode and press **Cmd-Shift-V**.
3. Edit the transcript or add a question, then press **Ctrl-S**. The contact
   sheet and numbered frames travel as image attachments in that turn. Each
   frame is labeled with its Scrawl timestamp. You can paste another recording
   or an ordinary clipboard screenshot into the same draft before sending.

The Mac reads the visual files named in the recording’s manifest. It sends
the transcript and PNGs and leaves source video and audio on the Mac. The
receiving host keeps the transfer in the user’s private
`~/.cache/strider/pastes/` directory. A completed Pi session stores its own
copy of the sent images. The 96 MiB transfer limit includes base64 encoding.
Rex gives a shortcut action 30 seconds, so connection speed can limit the
size of a recording you can paste. Strider inserts the draft only after the
complete transfer passes its checksum. [Rex action limits](https://www.superlogical.com/rex/docs/customize/actions#running-commands)

`:StriderStop` aborts the main-lane turn; `:StriderStopFlow` aborts active
Q/search/patch worker turns. `:StriderStatus` opens a compact summary of lane
state, pending controls, review progress, model/context widget lines, and the
last error.

## Choosing a backend

Type `/backends` in the composer or run `:StriderBackend` to pick Pi, Codex, or Claude. Give either command a backend name to switch directly. Strider remembers the choice for the project across Neovim restarts. The setup option sets the default for projects where you haven’t made a choice.

Switching an open chat creates a native conversation on the destination backend with the current user and assistant messages, available screenshots, and text from tool activity. Long tool results are shortened. The source conversation stays in its own history. The switch runs between chat turns and keeps your draft and read-only setting. New Q, search, patch, and review work uses the selected backend. Existing Q follow-ups and ongoing walkthroughs keep their original worker.

Pi is the default. With an authenticated Codex CLI on the Neovim host, this sets Codex as the default for new projects:

```lua
require("strider").setup({ backend = "codex" })
```

- Chat uses a persistent Codex thread. Reopening Neovim in the same project restores it. `/sessions` lists Codex conversations for that working directory, `/resume` switches threads, and `/new` starts fresh. Codex and Pi keep separate histories. Rex screenshot and Scrawl paste work with either backend.
- Q, search, patch, and review use independent, ephemeral worker threads. Follow-up questions reuse the Q worker. Search fills the existing results picker, patch uses the selected range, and Codex returns a structured review plan for `:StriderNext` and `:StriderPrev`.
- Chat starts read-only. Chat, Q, search, and review tell Codex when a turn is read-only and use its native read-only sandbox. Patch and writable chat run with full filesystem access and no approval prompts. These permissions are set explicitly for each thread and turn. Use `gR` in chat or `:StriderChatReadOnly off` to enable edits. Stop an active turn before toggling permissions.
- `/models` opens the model picker. `/thinking [level]` sets or cycles reasoning effort, and Shift-Tab cycles it from the composer. The composer header shows the selection.
- `/fork`, `/compact`, `:StriderStop`, and `:StriderTranscript` use native Codex operations. Pi extensions, its `/tree` and HTML export, and its `strider_vim` tool are specific to the Pi backend.

By default Codex selects the model and reasoning effort from its own configuration. Optional `codex_models` keys are `chat`, `q`, `fast`, `deep`, `search`, `patch`, and `review`. For Q, a matching fast/deep profile takes precedence over `q`. Use `codex_cmd` for a different executable or a native CLI profile:

```lua
require("strider").setup({
  backend = "codex",
  codex_cmd = { "codex", "-p", "work" }, -- optional existing Codex profile
  codex_models = { fast = { reasoning = "low" }, deep = { reasoning = "high" } },
})
```

If a read-only tool reports `bwrap: loopback: Failed RTM_NEWADDR: Operation not permitted` on Linux, run `codex sandbox -c 'sandbox_mode="read-only"' -- pwd` from the same project to check the host sandbox independently of Neovim.

The app-server integration was tested with Codex CLI 0.172.0. [Codex app-server protocol](https://developers.openai.com/codex/app-server)

### Claude Code

Run `claude auth login` on the Neovim host, then select `/backend claude`.
Strider launches Claude Code directly using its bidirectional streaming JSON
protocol. It uses your existing Claude configuration and project instructions.

```lua
require("strider").setup({
  backend = "claude", -- optional default for new projects
  claude_cmd = { "claude" },
  claude_models = {
    chat = { model = "sonnet", effort = "high" },
    fast = { model = "haiku" },
    deep = { model = "opus", effort = "high" },
  },
})
```

Profiles accept `chat`, `q`, `fast`, `deep`, `search`, `patch`, and `review`;
`reasoning` is an alias for `effort`. Omitted values use Claude's defaults.

- Chat streams text, thinking, and tool activity. Images from screenshot and
  Scrawl paste are sent as native image blocks. Main chat is saved in Claude's
  native project history and restored when Neovim reopens. `CLAUDE_CONFIG_DIR`
  is respected. `/sessions`, `/resume`, `/new`, and `:StriderTranscript` work.
- `/models` lists the models reported by Claude. `/thinking [level]` sets or
  cycles the selected model's supported effort levels. Changing effort restarts
  the worker and resumes the same conversation. `/compact [instructions]`
  requests native compaction, and `:StriderStop` interrupts the running turn.
- Sending another message during a turn queues a follow-up. It runs after the
  current Claude result; Stop cancels the queued messages too. Questions from
  Claude open Neovim pickers or inputs.
- Background processes such as preview servers can keep running after Claude
  finishes its answer. Chat and slash commands become available when the turn
  completes, without waiting for those processes to exit.
- Q, search, patch, and review use independent workers without persistent Claude
  session files. Review requests a structured plan; subsequent stop questions
  retain the review context. A forwarded review summary is saved locally and
  included in your next chat prompt without starting an extra model turn.
- Read-only turns allow inspection tools such as Read, Glob, Grep, and web
  search. Strider's permission hook denies Bash, edits, subagents, and unknown
  MCP tools in those turns. This is a tool permission guard, not an OS sandbox.
  Patch and writable chat allow tool execution. Stop before toggling chat
  permissions with `gR` or `:StriderChatReadOnly off`.
- Backend switches carry visible conversation text, images, and tool summaries.
  Claude receives the carried context with the next user prompt. Strider retains
  it across restarts, even before that first prompt.

Pi extensions, `/tree`, `/fork`, HTML export, and `strider_vim` are unavailable
on this backend; unsupported commands report an error and leave chat usable.
The transport handshake was checked against Claude Code 2.1.311; the automated
adapter tests use a local protocol fixture. Live provider testing requires a
valid Claude login. [Claude Agent SDK streaming protocol](https://github.com/anthropics/claude-agent-sdk-python)

## Lane Model Profiles

Strider starts a separate pi RPC process per lane. Configure startup model and
reasoning choices per lane with `setup({ lane_models = ... })`; existing worker
processes keep their current model until they are restarted.

```lua
require("strider").setup({
  model_env_var = "PI_MODEL_ENV", -- default
  lane_models = {
    chat = {
      default = { model = "openai/gpt-5.5", reasoning = "xhigh" },
      work = { model = "bedrock/opus4-6", reasoning = "high" },
    },
    q = {
      default = { model = "anthropic/claude-sonnet-4", reasoning = "low" },
      work = { model = "openai/gpt-5", reasoning = "xhigh" },
    },
    search = {
      default = { model = "openai/gpt-5-mini", reasoning = "low" },
      work = { model = "openai/gpt-5-search", reasoning = "medium" },
    },
  },
  q_models = {
    fast = { model = "codex-spark" },
    deep = "chat", -- use the resolved chat/main lane model
  },
  q_default_model = "fast",
})
```

`PI_MODEL_ENV=work` selects each lane's `work` profile; unset, empty, or
`default` selects `default`. If a lane lacks the requested profile, it falls
back to that lane's `default`. Lane keys are `chat`/`main`, `q` (including
`q-2`, `q-3`, ...), `search`/`flow`, `patch`, `review`, plus a top-level
`default` fallback. Use either `reasoning` or pi's `thinking` key; both map to
pi's `--thinking` startup option.

StriderQ also has lightweight per-question presets. `fast` defaults to
`codex-spark`; `deep` resolves to the same profile the chat/main lane would use.
These presets override `lane_models.q` for submitted Q workers; set a preset to
`"q"` if you want it to use the legacy Q lane profile. Pass `--fast` or
`--deep` to `:StriderQ`, or press `<Tab>` in the Q prompt to switch before
submitting.

## Live Neovim Tool

Strider exposes an always-available `strider_vim` tool to the agent. There is no
separate `:StriderVim` command: ask in `:StriderChat`, `:StriderQ`, or another
agent surface, and the model can call the tool when live editor state matters.

The tool takes:

- `intent` — a short human-readable description for the Strider log
- `lua` — arbitrary Lua executed inside the current Neovim, with access to
  `vim.api`, `vim.fn`, `vim.cmd`, `vim.lsp`, `vim.diagnostic`, plugin APIs,
  key feeding, buffers, windows, tabs, and the rest of the live editor process

Strider does not apply an allowlist or confirmation layer. Routine inspection is
silent except for a compact log line such as:

```text
• Vim: inspect current LSP clients
```

The Lua source and full tool result remain in pi's session/tool history. Strider
does not render inspection code inline by default. If the Lua mutates editor
state — opens files, moves windows, changes options, feeds keys — you see that
because your Neovim session changes.

## Session Storage

Open `:StriderChat` in the same working directory to resume the last main chat with
its visible history. Select an older chat once with `:StriderSessions` or start fresh
with `/new`. Pi stores the transcript in its existing JSONL session files.
Set `sessionDir` in the project's Pi settings to use repo-local sessions.

```json
// .pi/settings.json
{
  "sessionDir": ".pi/sessions"
}
```

Because Strider starts pi with the project as the working directory, pi will
create and list sessions there. Use `/sessions` or `:StriderSessions` to browse
saved sessions, and `/resume <id-or-path>` or `:StriderResume <id-or-path>` to
resume directly. Session JSONL can include prompts, file contents, tool output,
and secrets, so this repo's `.gitignore` excludes `.pi/sessions/` by default.

## Review Flow

Review is pre-planned. The model commits to a full ordered list of stops up
front, and `:StriderNext` / `:StriderPrev` move mechanically through that plan.

1. You prompt. If you mention a diff, PR, or branch changes, the model plans a
   diff review. A visual selection plans a selection review. Otherwise it is
   free-form. On the review start editor, `<C-g>c` toggles whether the review
   starts fresh or copies the main chat transcript as background context.
2. The model calls `strider_plan` with ordered stops, file ranges, titles,
   hooks, and explanations.
3. The plan appears in the review pane as a table of contents.
4. `:StriderNext` / `:StriderPrev` walk the fixed plan. `:StriderNext!` accepts
   the current stop before advancing.
5. `:StriderReview <question>` during a review asks about the current stop.
   Plain answers render in the review pane without opening the review log;
   ranged questions render as inline block annotations.

Review mode is read-only. Comments stay local and are fed back to the agent
when the review ends. No external sync is performed.

## Log Rendering

The main chat gutter shows `›` for your question and `•` for a reply. Commentary
stays where it streamed. Assistant Markdown stays intact for copying, including
fenced code and lists. With `render-markdown.nvim`, Strider formats headings
and code blocks in its own windows.

Tables wrap long cells inside their columns and adapt to the pane width. Very
narrow panes show each row as labeled fields. Inline emphasis, code, and links
remain readable; copying and saved history retain the original Markdown. If the
same buffer appears in multiple panes, tables fit the narrowest one. Neovim can
leave extra vertical spacing where a long concealed source row would wrap.

Main chat follows your editor colorscheme by default. Use
`:StriderChatTheme codex` for a neutral dark palette, or press Tab after
`:StriderChatTheme ` to pick an installed colorscheme. The change applies
immediately to the conversation, composer, pinned prompt and transcript detail.
`:StriderChatTheme off` restores the editor colors.

To keep a chat theme across restarts, add `chat_theme = "codex"` to your existing
`require("strider").setup({ ... })`. You can also use a scheme name such as
`"morning"` for a light background. Strider loads the scheme from Neovim's
runtime and package paths in an isolated process on first use, with the
scheme's own defaults. Your code windows keep their usual colors.

Thinking streams in place, then folds into a `Thought` row. Consecutive reads,
searches and listings share an `Explored` row. Use `za` in the log to toggle
a fold. An opened group stays open as more results arrive. Running shell
commands show their last five output lines. Successful output folds at completion.
A failed command keeps its diagnostic and any reported exit status visible
through later retries. Turns lasting at least ten seconds end with a `Worked for` footer.

Press Enter on a tool or its `… +N lines` preview to open the output Pi retained.
On a folded group of several calls, Enter first reveals the calls.
`:StriderTranscript` opens the full active branch for searching and copying.
Press `q` to close either detail view. These controls also work after reopening a chat.

A turn's successful edits and writes share an `Edited N files` summary. Counts
sum the additions and removals Pi reported across those operations. A write
without a diff contributes to the file count. If only some calls supplied a
diff, the summary labels the line counts `reported`. Failed edits keep their
diagnostic visible.

- Expand the summary and a file with `za` or Enter. Press Enter on a hunk or
  diff line to open its recorded location in the code pane. `gf` on a file row
  jumps straight there. On a large edit, Enter on `… load remaining diff`
  retrieves the remaining hunks from Pi. `g<CR>` opens the retained tool result.
- Use `gf` or Enter on a Markdown file link or a path such as
  `lua/strider/init.lua:42` in an answer. Relative paths resolve against the
  chat's working directory. Use `:StriderBack` to return to your place in chat.
  Use `gx` to open an HTTP or HTTPS link in your browser.
- Read results use fenced code blocks tagged with the file language.
- `bash`, `grep`, `ls`, and `find` output renders as compact transcript rows
  with a muted gutter and count metadata for list tools. Search/list headers
  include their meaningful arguments, such as `grep "term" in src` or
  `find *.lua in lua/strider`.
- Tool output shows up to 5 visible lines, keeping the beginning and end with
  a muted Codex-style `… +N lines` marker when middle lines are hidden.
- Compact command output keeps the original text after a muted gutter so
  markdown-looking output cannot render as headings, lists, blockquotes,
  tables, or fences.
- `strider_vim` renders only `• Vim: <intent>` by default. The executed Lua and
  raw result stay in pi's tool-call history rather than the visible log.

The log tails new output only while the visible log window is already at the
bottom. Scrolling up pauses follow-mode until you jump back to the tail. The log
winbar shows model, thinking level, context usage, and running cost.

## Rex status

Start Neovim in a Rex terminal and use Strider as usual. Rex shows activity in
unfocused tabs and flags a result or a pending question in its session picker.
Each editor publishes one Strider status. A question or approval takes priority
while other workers continue. The status contains the operation and state.
Prompts, filenames and tool output stay in the editor and Pi session.

For tmux inside Rex, enable `set -g allow-passthrough on` in tmux. To turn
reporting off in Strider, set `rex_status = false` in `setup`.
[Rex Program Status Protocol](https://www.superlogical.com/rex/docs/build/program-status)

## Clarify

During `:StriderChat` and `:StriderPatch`, the model may pause to ask a
clarifying question, propose a plan, or confirm a destructive action via the
`strider_clarify` tool.

On main chat, questions and plan bodies render inline in the chat log and the
compose buffer is used for the reply. For plan proposals, Strider seeds compose
with the proposed plan: submit it unchanged to accept, edit and submit to
modify, or press `<Esc><Esc>` to reject.

On flow workers (`:StriderQ`, `:StriderSearch`, `:StriderPatch`), clarify
prompts stay popup-based and their transcript lands in that worker's log.

## StriderQ And Patch

`:StriderQ` opens a floating editor for a side question without popping open
main chat. Use `--fast`/`--deep`, or press `<Tab>` in the editor, to choose the
Q model before submitting. Range-based Q includes the selected excerpt in the
prompt. Each submitted question creates a named answer record and its own worker
process; the first keeps the legacy `strider://StriderQAnswer` buffer and later
records use `strider://flow-card/q/N`. No answer window opens automatically;
completion leaves a low-disruption cue. Use `:StriderQLatest` to open the newest
answer directly, or pick answers with `:StriderQs` / `:StriderCards`; all open in
a normal split. In the split, `a` opens a follow-up prompt that reuses the
same Q worker and answer record; follow-up question lines use the distinct `↳`
marker. `q` closes the split, `d` dismisses the answer
record, `o` opens its worker log, and `[c`/`]c` moves between Q records.
`:StriderQ!` behaves like `:StriderQ` and is kept for muscle memory; every new
submission starts another Q worker, so multiple StriderQ answers can run
concurrently. The full transcript, including reasoning and tool calls, lands in
that answer's worker log (`:StriderLogQ` for the first Q,
`strider://StriderLogQ-N` for later Qs).

`:StriderPatch` is for hyper-local edits: one function or region at a time. It
requires a visual range or an active review item, embeds the excerpt and range
in the prompt, and instructs the model to stay inside the selection. Patch runs
on the dedicated patch worker and records a background summary. Use
`:StriderPatchLatest` or `:StriderPatches` to open the patch request, target,
touched files, diff blocks, and final summary in a normal split; the full
transcript remains in `:StriderLogPatch`.
