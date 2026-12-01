# Saved sessions

Strider surfaces pi's existing session persistence. It does not create a second
session store: pi remains the source of truth and Strider adds Neovim commands
for browsing and resuming saved JSONL session files.

## Opening chat again

Open `:StriderChat` in the same working directory to continue the last main
chat. The log rebuilds questions, commentary, completed thoughts, tool activity,
answers and accepted review summaries from the active branch, including turns
from before compaction, up to `log_max_lines`. Reopened groups start folded.
The per-turn edit summary uses saved tool results. Expand it to jump to a
recorded hunk in the current file. `g<CR>` opens the retained tool output. `:StriderTranscript` opens
the full branch in a searchable, read-only split. Closing Neovim ends its worker. Unsent compose text, pending
editor dialogs, and review progress live in the running editor.

To adopt an older session, choose it once with `:StriderSessions` or
`:StriderResume`. Future opens go straight to it. Use `/new` in compose to
start fresh. If the bookmarked file has been moved or removed, chat starts fresh.

Strider stores the selected Pi path under `stdpath("state")/strider/chats/`,
keyed by working directory and Pi directory overrides. Other lanes and terminal
Pi sessions do not change the bookmark. When a second Neovim opens the same
project while the first has chat open, it gets a separate chat available in the
picker. Explicit Pi session-selection flags in `pi_cmd` take precedence and
leave the automatic bookmark alone.

## Repo-local sessions

A project can opt into repo-local sessions with pi's project settings file:

```json
// .pi/settings.json
{
  "sessionDir": ".pi/sessions"
}
```

Strider starts pi RPC with the project as `cwd`, so pi automatically creates and
lists sessions in that directory. If `sessionDir` is not configured, pi's default
session directory is used. If users pass an explicit `--session-dir` via
`pi_cmd`, Strider uses the active pi session manager's directory.

Session JSONL can contain prompts, file contents, tool output, logs, and secrets.
This repo's root `.gitignore` excludes `.pi/sessions/` by default; keep that
rule unless you explicitly want to commit or share sessions.

## Commands

- `/sessions` — browse saved sessions for the current project/session directory.
- `/resume` — browse saved sessions, same as `/sessions`.
- `/resume <id-or-path>` — resume by session id prefix or JSONL path.
- `/switch_session <id-or-path>` — explicit alias for `/resume <id-or-path>`.
- `:StriderSessions` — Vim command for `/sessions` on the main lane.
- `:StriderResume [id-or-path]` — Vim command for `/resume [id-or-path]` on the
  main lane.

The picker labels show the current-session marker, modified time, session name
(or the first user question with Strider’s prompt instructions removed), short id, and message count.

## Behavior

- Session id resolution searches the active project/session directory first.
- If no local session matches, Strider falls back to pi's global session list.
- Ambiguous id prefixes open a picker when UI is available.
- Switching sessions replaces the visible chat with the selected branch.
- Navigating with `/tree` or forking refreshes the displayed conversation. Pi
  records the selected branch on a tree jump so it also reopens there.
