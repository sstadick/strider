# strider

> [!WARNING]
> This plugin has been largely vibe-coded. If you are not comfortable with that (I'm not totally sure I am either), move along.

> [!IMPORTANT]
> This project was written for me, to be useful for me. PRs are welcome, but they will be strictly gated to not add feature bloat.

Strider brings Pi, Codex, or Claude Code into Neovim. It keeps
main chat, flow work, and review on dedicated lanes, with scoped commands for
search, patch, side questions, and walkthroughs.

The default backend uses your existing Pi models, extensions, and sessions.
Type `/backends` in chat or run `:StriderBackend` to continue the conversation on Pi, Codex, or Claude. Strider remembers your choice per project.
[Backend setup and differences](docs/usage.md#choosing-a-backend)

## Examples

Each example pairs commands with the rendered recording under
[`recordings/`](recordings/), so the demo GIFs are pulled into this README.

### Search the codebase without opening the main chat

```vim
:StriderSearch where is the main entrypoint?
```

![Search demo](recordings/search.gif)

### Start a planned file walkthrough

```vim
:StriderReview file
:StriderNext!
:StriderStatus
:StriderPrev
```

![Planned file review demo](recordings/review-file.gif)

### Review a diff

```vim
:StriderReview diff
```

![Diff review demo](recordings/review-diff.gif)

### Chain search results into a review

```vim
:StriderSearch show all entry roots
:StriderReview searches
```

![Search-to-review demo](recordings/review-searches.gif)

### Use the review popup flow

```vim
:StriderReview
" type file, then submit
:StriderReview
" type why does this mount App?, then submit
```

![Review popup demo](recordings/review-popup.gif)

### Ask about the current review stop

```vim
:StriderReview file
:'<,'>StriderReview why does this block matter?
```

![Selection-scoped review question demo](recordings/review-selection.gif)

### Leave review comments

```vim
:StriderReview file
:'<,'>StriderComment
" This branch needs a clearer name
" Maybe mention root rendering too
```

![Review comment demo](recordings/review-comment.gif)

### Patch a small selected range

```vim
:'<,'>StriderPatch change the greeting literal from hi to hello
:StriderPatchLatest
```

![Patch demo](recordings/patch.gif)

### Ask a side question on a dedicated Q worker

```vim
:StriderChat add loading states to the lobby flow
:StriderQ what does the App component even do here?
:StriderQLatest
```

![StriderQ tangent demo](recordings/tangent.gif)

### Work in chat, then review the diff

```vim
:StriderChat add loading states to the lobby flow
:StriderReview walk me through the diff on this branch
:'<,'>StriderComment this branch needs a clearer empty state
:StriderNext
```

![Chat-to-review demo](recordings/chat-review.gif)

### Approve a plan in chat

```vim
:StriderChat
" propose a plan before changing files
" review/edit the compose-seeded plan, then submit
```

![Chat plan approval demo](recordings/chat-plan.gif)

### Keep chat read-only

```vim
:StriderChat
:StriderChatReadOnly on
" change the greeting literal, but stay read-only
```

![Read-only chat demo](recordings/chat-readonly.gif)

### Inspect reasoning and tool output in the chat log

```vim
:StriderChat add a banner
```

![Reasoning log demo](recordings/reasoning-log.gif)

Most popup commands submit with `<C-s>` and cancel with `<Esc><Esc>`. When
starting a new `:StriderReview`, `<C-g>c` toggles whether that review starts
fresh or copies the main chat transcript as background context.
`:StriderChat` opens a right-side split log plus compose stack; toggling it
closed hides the chat surfaces. If chat was the only visible surface, Strider
leaves you in a new empty buffer. With arguments it prefills compose so you can
edit before sending. The empty compose hint says when `<C-s>` sends a new prompt
versus a steer for an in-flight turn.

## Features

- Planned reviews: `:StriderReview` builds a full ordered set of stops up front.
  `:StriderNext` and `:StriderPrev` navigate mechanically; `:StriderNext!`
  accepts the current stop before advancing.
- Dedicated workers: main chat, search, patch, review, and each StriderQ answer
  have their own transcript, in-flight state, and pi worker process.
- Scoped guardrails: review/search/plan are read-only; patch prompts are
  selection-scoped and intended for small local edits.
- Native Neovim UI: split chat log/compose, on-demand split Q answers,
  background patch summaries, quickfix/pickers, inline review annotations,
  comments, and touched-file
  navigation. Prompt markers distinguish normal prompts (`›`), steers (`»`),
  and Q follow-ups (`↳`).
- Main chat folds finished thinking and groups file reads and searches. Failed
  commands keep their diagnostic visible. Use `za` to expand a group, Enter on
  a result to inspect it, and `:StriderTranscript` to search the active branch.
- A turn's edits share a file summary. Expand a file to inspect its hunks,
  jump into code with Enter or `gf`, and return with `:StriderBack`.
- In a Rex terminal, Strider reports work, questions, approvals and completion
  to the tab and session picker. [Rex setup](docs/usage.md#rex-status)
- pi controls in compose: `/models`, `/tree`, `/thinking`, `/compact`, `/new`,
  `/fork`, `/export`, `/sessions`, `/resume`, and `/switch_session`; raw RPC
  commands like `/compact` show `Working` in the compose/log winbars until pi
  replies.
- Live Neovim access: the always-available `strider_vim` tool lets the agent run
  arbitrary Lua inside the current Neovim. Strider logs only the tool's `intent`
  by default, so routine state inspection stays quiet while editor-changing Lua
  visibly affects your session.
- Status and control surfaces: `:StriderStatus` summarizes lane state, context,
  cost, review progress, pending controls, and recent errors.

## Install

Strider supports Neovim 0.12+ and the built-in `vim.pack` package manager.
That is the only supported install path.

```lua
vim.pack.add({
  "https://github.com/nvim-treesitter/nvim-treesitter",
  "https://github.com/MeanderingProgrammer/render-markdown.nvim",
  "https://github.com/sstadick/strider",
}, { load = true })

require("strider").setup()
```

Run `:StriderBackend codex` to use Codex in the current project. To make Codex your default for new projects, add `backend = "codex"` to your Strider setup.

For Claude Code, authenticate with `claude auth login`, then run `:StriderBackend claude`. Use `backend = "claude"` to make it the default for new projects. [Claude setup and supported commands](docs/usage.md#claude-code)

Optional Pi lane-specific startup models can be selected with `PI_MODEL_ENV`:

```lua
require("strider").setup({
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

Unset/empty/`default` uses each lane's `default`; `PI_MODEL_ENV=work` selects
`work` where present. StriderQ uses `q_models.fast`/`q_models.deep` per question;
set a preset to `"q"` to route it through `lane_models.q`.

Install the Tree-sitter parsers you expect Strider to render in logs and review
panes:

```vim
:TSInstall markdown markdown_inline lua typescript tsx javascript python bash
```

## Requirements

- Neovim 0.12+
- Git, used by Neovim's built-in `vim.pack`
- A configured backend on the Neovim host. Pi uses `pi` 1.3.0+ with a configured provider. Codex uses the authenticated `codex` CLI with `app-server` support. Claude uses the authenticated `claude` CLI with bidirectional `stream-json` support.
- `nvim-treesitter` with `markdown`, `markdown_inline`, and language parsers
  for files you expect to inspect
- `render-markdown.nvim`
- `telescope.nvim` or `fzf-lua` optional; Strider falls back to `vim.ui.select`

## Core Commands

| Command | Purpose |
|---|---|
| `:StriderChat [prompt]` | Main chat log + compose; bare command toggles the split surfaces |
| `:StriderChatTheme {name}` | Use `codex` or an installed colorscheme for main chat. Use `off` to follow the editor. |
| `:StriderChatReadOnly [on\|off\|toggle]` | Toggle chat read-only prompting and edit/write tool blocking; compose shows `RO` |
| `:StriderReview [prompt]` | Planned review walkthrough or current-stop question |
| `:StriderReviewItems` | Pick any stop from the active review plan |
| `:StriderReviewSummary` | Edit/confirm the completed review summary before forwarding |
| `:StriderSearch {prompt}` | Structured code search |
| `:StriderSearches` | Reopen recent search result sets |
| `:StriderQ[!] [--fast\|--deep] [prompt]` | Quick side question; choose fast/deep model before submit |
| `:StriderQs` | Pick a completed/running StriderQ answer and open it in a split |
| `:StriderQLatest` | Open the newest StriderQ answer directly in a split |
| `:StriderPatches` | Pick a completed/running patch summary and open it in a split |
| `:StriderPatchLatest` | Open the newest patch summary directly in a split |
| `:StriderCards` | Pick an existing Chat/Q/Patch surface |
| `:StriderCardsClear[!]` | Dismiss completed surfaces; `!` includes running surfaces |
| `:'<,'>StriderPatch [prompt]` | Selection-scoped patch |
| `:StriderNext` / `:StriderPrev` | Move through review stops |
| `:StriderComment [text]` | Record a review comment |
| `:StriderComments` | Browse recorded review comments |
| `:StriderLogFlow` / `:StriderLogQ` / `:StriderLogPatch` / `:StriderLogReview` | Toggle lane diagnostic logs |
| `:StriderStatus` | Show lane/status/control summary |
| `:StriderRetry` | Re-dispatch a stalled review plan turn |
| `:StriderStop` | Abort the main-lane turn |
| `:StriderStopFlow` | Abort active Q/Search/Patch worker turns |
| `:StriderBackend [pi\|codex\|claude]` | Pick a backend or switch directly, carrying the current chat |
| `:StriderSessions` | Browse saved sessions on the selected backend |
| `:StriderResume [id-or-path]` | Resume a saved session on the selected backend |

See [docs/usage.md](docs/usage.md) for the full command list and workflow
details.

## Suggested keybinds

These are the maintainer's Strider mappings, with `<leader>` set to Space.
They keep all Strider actions under `<leader>s`:

```lua
vim.g.mapleader = " "

vim.keymap.set({ "n", "v" }, "<leader>sc", ":StriderChat<CR>")
vim.keymap.set({ "n", "v" }, "<leader>ss", ":StriderSearch<CR>")
vim.keymap.set({ "n", "v" }, "<leader>sr", ":StriderReview<CR>")
vim.keymap.set({ "n", "v" }, "<leader>sp", ":StriderPatch<CR>")
vim.keymap.set({ "n", "v" }, "<leader>sq", ":StriderQ<CR>")
vim.keymap.set("n", "<leader>sQ", ":StriderQs<CR>")
vim.keymap.set("n", "<leader>so", ":StriderQLatest<CR>")
vim.keymap.set("n", "<leader>sb", ":StriderCards<CR>")
vim.keymap.set("n", "<leader>sd", ":StriderCardsClear<CR>")
vim.keymap.set("n", "<leader>sD", ":StriderCardsClear!<CR>")
vim.keymap.set("n", "<leader>sC", ":StriderComment<CR>")
vim.keymap.set("v", "<leader>sC", ":StriderComment ")
vim.keymap.set("n", "<leader>sm", ":StriderComments<CR>")
vim.keymap.set("n", "<leader>sn", ":StriderNext<CR>")
vim.keymap.set("n", "<leader>sa", ":StriderNext!<CR>")
vim.keymap.set("n", "<leader>sN", ":StriderPrev<CR>")
vim.keymap.set("n", "<leader>si", ":StriderReviewItems<CR>")
vim.keymap.set("n", "<leader>sl", ":StriderLogFlow<CR>")
vim.keymap.set("n", "<leader>sS", ":StriderSearches<CR>")
vim.keymap.set("n", "<leader>st", ":StriderStatus<CR>")
vim.keymap.set("n", "<leader>sx", ":StriderStop<CR>")
vim.keymap.set("n", "<leader>sX", ":StriderStopFlow<CR>")
vim.keymap.set("n", "<leader>sR", ":StriderRetry<CR>")
vim.keymap.set("n", "<leader>sh", ":StriderSessions<CR>")
```

## Session storage

Opening `:StriderChat` in the same working directory continues your last main
chat and shows its questions and answers. Use `:StriderSessions` to pick an
older conversation (including one from before this update), or type `/new` in
compose for a fresh chat. Side questions and reviews keep their own sessions.

Pi stores the conversation in its existing JSONL session files. To keep sessions repo-local,
add a pi project settings file:

```json
// .pi/settings.json
{
  "sessionDir": ".pi/sessions"
}
```

Then `/sessions` or `:StriderSessions` browses saved sessions in that directory,
and `/resume <id-or-path>` or `:StriderResume <id-or-path>` resumes one directly.
Session files can contain prompts, file contents, command output, and secrets, so
this repo's `.gitignore` excludes `.pi/sessions/` by default. Keep that ignore
rule unless you explicitly want to share sessions.

## Development

Run pi against this extension only:

```bash
pi --no-extensions --extension ./pi/strider-stepper.ts
pi --mode rpc --no-extensions --extension ./pi/strider-stepper.ts
```

Run the default fake-backend test suite:

```bash
python3 -m unittest discover -s tests -p 'test_*.py'
```

Format Lua before committing:

```bash
stylua lua plugin tests/support/minimal_init.lua
```

Check file sizes and demo freshness against the repo conventions:

```bash
python3 scripts/count_lines.py
python3 scripts/check_recordings.py
```

Optional real-pi smoke test:

```bash
STRIDER_TEST_REAL_PI=1 python3 -m unittest tests.test_real_pi_smoke
```

## Docs

- [docs/usage.md](docs/usage.md) - commands and workflow details
- [docs/architecture.md](docs/architecture.md) - components, flows, RPC events
- [docs/review-mode.md](docs/review-mode.md) - review lifecycle and state
- [docs/review-planning.md](docs/review-planning.md) - review planning design
- [docs/clarify-plan.md](docs/clarify-plan.md) - clarify tool design notes
- [docs/message-queue.md](docs/message-queue.md) - planned editable follow-up queue
- [docs/saved-sessions.md](docs/saved-sessions.md) - session storage and resume flow
- [recordings/README.md](recordings/README.md) - demo recording workflow
