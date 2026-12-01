# Strider UX Improvements

## Proposal

- Date proposed: 2026-04-23
- Implementation status: partial; the review-end summary surface and
  `:StriderStatus` shipped, while the remaining items below are backlog.

## Shipped from this list

- `:StriderNext` end behavior now lands in a completed review state, and the
  editable summary confirmation is available through `:StriderReviewSummary`.
- `:StriderStatus` shows lane, model, thinking, context, pending request,
  review progress, and last error.

## Backlog

1. Make active state impossible to miss: show idle, running, waiting for clarify, stopped, and failed states consistently.
2. Improve review stop acceptance: distinguish accepted stops from merely visited stops without adding another top-level command.
3. Add review progress persistence: restore comments, accepted stops, current index, and summary state after interruption.
4. Better pending-turn controls: expose `:StriderStop`, retry, steer, and clarify behavior while a turn is running.
5. Clarify flow polish: show a compact waiting card outside the transcript, not just a log block.
6. Review pane hierarchy: tighten the current stop card and make bulky excerpt or TOC sections less dominant.
7. Inline annotation affordances: distinguish the planned stop annotation from a ranged follow-up answer.
8. Search result confidence: mark exact, likely, and weak matches in picker or quickfix labels.
9. Patch preview and confirm: require explicit acceptance when a patch escapes the selected range.
10. Session tree ergonomics: make `/tree` labels clearer for branches, forks, and the current leaf.

## Codex-style chat roadmap

Proposed 2026-12-01 for the main Neovim chat. Strider already has prompt and reply gutters, themed Markdown, five-line tool previews, inline edit diffs, elapsed time while working, scroll-follow that pauses when you read back, and per-project resume. Build on those. The reference is the terminal UI in the installed Codex CLI 0.172.0. The keybindings and split behavior below are proposals for Neovim. [Grouped exploration](https://github.com/openai/codex/blob/rust-v0.172.0/codex-rs/tui/src/exec_cell/model.rs) · [Completed turn snapshot](https://github.com/openai/codex/blob/rust-v0.172.0/codex-rs/tui/src/chatwidget/snapshots/codex_tui__chatwidget__tests__final_worked_for_uses_cumulative_turn_duration.snap)

### First batch — make the answer easy to find

Implemented in the main chat. Use `za` to toggle activity, Enter on a tool to
inspect its retained output, and `:StriderTranscript` to search the full active branch.

1. **Fold finished thinking.** Show the active thinking block as it streams. On completion, leave one muted `Thought` row. Use native `za` to inspect it. Preserve a fold the user deliberately opens when the next event arrives.
2. **Group exploration.** Consecutive reads, searches and directory listings can occupy one row such as `Explored 4 files · 2 searches`. Expand to see filenames, queries and individual results. End the group at user input, visible assistant commentary, an edit or a failure. Route parallel results by tool-call ID.
3. **Give commands a useful lifecycle.** Show the current command and a short tail while it runs. Collapse routine success. Keep a failure's exit status and best available diagnostic visible, including when the model retries successfully. Make the existing `… +N lines` affordance open the output Pi retained.
4. **Keep commentary and the final answer stable.** Text before a tool call stays where the assistant said it. Finalize the same block in place. Add one subdued `Worked for 14s` footer on turns of ten seconds or longer.
5. **Make detail available after restart.** Rebuild the same compact turn from the active Pi branch. Open a single block with `za` or a full transcript in a scratch split for search and copying. Load lengthy tool bodies on demand. Keep user-visible thinking, tools and commentary in event order. [Current history projection](../../pi/chat-history.ts) · [Current live message handling](../../lua/strider/rpc/messages.lua)

### Second batch — inspect code and navigate

Items 6 and 7 are implemented in main chat, including saved conversations.
[Chat navigation controls](../../docs/usage.md#log-rendering)

6. **Roll up changes by turn.** Show `Edited 3 files +24 −7`. Expand to file and hunk, then open the location in the existing code window. Use the actual edit results for that turn so unrelated working-tree changes stay separate.
7. **Make references actionable.** Recognize a Markdown file link, a bare project path, and a path with a line number. Offer `gf` or Enter to jump and a return jump to chat. Resolve relative paths against the session directory. Open web links explicitly.
8. **Make code easy to take away.** Offer yank-code under the cursor and yank-reply as Markdown. Preserve whitespace and source characters. A long code block can open in a syntax-highlighted scratch buffer with horizontal scrolling.
9. **Design Markdown for the right split.** Test at 40, 60 and 100 columns. Give wrapped bullets hanging indents, keep nested lists and checkboxes legible, and switch wide tables to labeled rows when columns would become unreadable. Exercise quotes, inline code, wide characters, partial fences and the optional-renderer fallback. [Codex Markdown renderer](https://github.com/openai/codex/blob/rust-v0.172.0/codex-rs/tui/src/markdown_render.rs)
10. **Navigate by conversation turn.** Jump to the previous or next prompt, last answer, or last failure. While scrolled up, a small `↓ New output` indicator should return to the live tail. Expanding a fold, resizing the pane, or receiving parallel tool results should preserve the reader's position and selection.

### Third batch — make the composer and session controls discoverable

11. **Consolidate status.** Give model, read-only mode and context one home. Use the transient line for the current action, elapsed time, waiting for input, interruption or failure. Put the longer stats in the existing status view.
12. **Complete commands and references.** Typing `/` should list supported commands with their effect and arguments. Typing `@` should find a project file or open buffer. Offer the current visual selection as a removable attachment. [Codex composer](https://github.com/openai/codex/blob/rust-v0.172.0/codex-rs/tui/src/bottom_pane/chat_composer.rs)
13. **Distinguish steer, queue and stop.** Keep the existing send/steer gesture. Add an explicit “send after this turn” action using Pi's `follow_up`. Show queued text with edit/remove actions where Pi supports them. After an interruption, keep partial output and offer to return the request to compose for editing.
14. **Recall prompts and recover drafts.** Search previously sent prompts without disturbing the current draft. Restore an unsent draft per conversation on reopen. Give large pastes and images compact, removable labels, with a way to inspect exactly what will be sent. Support the Linux clipboard used on this machine.
15. **Make decisions visible.** When Pi needs clarification or plan approval, show the question and available actions beside compose. After answering, leave a small record of the choice at that point in the conversation.
16. **Improve finding your place.** Add session renaming and text search, preview the last exchange in the picker, and show the current branch in `/tree`. Surface a finished Q, patch or review as a small link to its existing card when relevant. Put available log and compose actions behind buffer-local `?` help.

### Implementation and validation

Use one small representation of a turn's display blocks for live RPC and replay. Give blocks stable IDs and use extmarks for locations. Keep transcript data in Pi and view state in Neovim. Start with a tool-call ID and a reference for loading its retained result. That gives grouping, folds, copying and replay a shared implementation.

The priority comes from 19 local Pi session files identifiable by a Strider first prompt. They contained 965 tool results and 91 assistant messages with visible text. Across those files, 413 read/search/list calls fell into 86 consecutive groups of two or more. Of the 965 tool results, 73 were marked as errors. These counts describe recorded events across stored branches. Measuring which rows the user opens would require interaction data.

Replay a representative turn with parallel reads, a failed command, an edit and a final answer. Check it live, after resizing, and after reopening the session. Compare the number of screen rows between question and answer and verify that the failure is visible and the original output can be copied. If priorities are still unclear, opt-in local counts of fold opens, jumps and yanks can show which details people use without recording prompt or output text.
