import type { ExtensionAPI, ExtensionContext } from "@mariozechner/pi-coding-agent";
import { reviewSummaryType } from "./review-summary.js";
import { displayUserMessage } from "./strider-prompts.js";

type Entry = ReturnType<ExtensionContext["sessionManager"]["getBranch"]>[number];
type Message = Extract<Entry, { type: "message" }>["message"];
type Result = Extract<Message, { role: "toolResult" }>;
type Preview = { count: number; head: string[]; tail: string[] };
type Call = {
	id: string; name: string; args: Record<string, unknown>; status: string; ref?: string;
	preview?: Preview; exit?: number; diagnostic?: string; diff?: string; added?: number; removed?: number; first_line?: number; truncated?: boolean;
};
type Block = { role: string; text: string } | { role: "tool"; call: Call } | { role: "tool_error" };

function contentText(content: string | readonly { type: string; text?: string }[]) {
	return typeof content === "string" ? content : content.flatMap(part =>
		part.type === "text" ? [part.text ?? ""] : part.type === "image" ? ["[image]"] : []).join("\n");
}

// Slice by code point so clipped previews remain valid text.
function clip(text: string, limit: number, suffix: string) {
	if (text.length <= limit) return text;
	const prefix = [...text.slice(0, 2 * limit)].slice(0, limit).join("");
	return prefix.length < text.length ? prefix + suffix : text;
}

function preview(text: string): Preview | undefined {
	const lines = text.split("\n");
	while (lines.length && (!lines.at(-1) || /^\[\d+ more lines in file\..*\]$/.test(lines.at(-1)!))) lines.pop();
	if (!lines.length) return;
	const clipLine = (line: string) => clip(line, 512, "…");
	return {
		count: lines.length,
		head: (lines.length > 5 ? lines.slice(0, 2) : lines).map(clipLine),
		tail: lines.length > 5 ? lines.slice(-2).map(clipLine) : [],
	};
}

const displayArgs = ["path", "command", "pattern", "glob", "ignoreCase", "literal", "context", "limit", "offset", "intent", "task", "agent"];

function resultBody(msg: Result) {
	const details = msg.details as { diff?: string } | undefined;
	return [contentText(msg.content), details?.diff].filter(Boolean).join("\n\n");
}

function finishCall(call: Call, msg: Result, entryId: string) {
	const text = contentText(msg.content);
	const details = msg.details as { exitCode?: number; diff?: string; firstChangedLine?: number } | undefined;
	call.status = msg.isError ? "error" : "done";
	call.ref = entryId;
	call.first_line = details?.firstChangedLine;
	call.preview = preview(text);
	const exit = details?.exitCode ?? Number(text.match(/Command exited with code (\d+)\s*$/)?.[1]);
	if (Number.isFinite(exit)) call.exit = exit;
	if (msg.isError) {
		const diagnostic = text.replace(/Command exited with code \d+\s*$/, "").trim().split("\n").at(-1);
		if (diagnostic) call.diagnostic = clip(diagnostic, 512, "");
	}
	if (typeof details?.diff === "string" && details.diff) {
		call.added = (details.diff.match(/^\+(?!\+\+)/gm) || []).length;
		call.removed = (details.diff.match(/^-(?!--)/gm) || []).length;
		call.diff = clip(details.diff, 4096, "\n…");
		if (call.diff !== details.diff) call.truncated = true;
	}
}

function assistantBlocks(msg: Extract<Message, { role: "assistant" }>, calls: Map<string, Call>, full: boolean) {
	const blocks: Block[] = [], pending: Block[] = [];
	for (const part of msg.content) {
		if (part.type === "text" && part.text.trim()) blocks.push({ role: "assistant", text: part.text });
		if (part.type === "thinking" && !part.redacted && part.thinking?.trim()) {
			blocks.push({ role: "thinking", text: part.thinking.trim() });
		}
		if (part.type !== "toolCall") continue;
		if (full) {
			blocks.push({ role: part.name, text: JSON.stringify(part.arguments, null, 2) });
		} else {
			const args = Object.fromEntries(displayArgs.filter(key => part.arguments?.[key] != null)
				.map(key => [key, part.arguments[key]]));
			const call: Call = { id: part.id, name: part.name, args, status: "interrupted" };
			calls.set(call.id, call);
			pending.push({ role: "tool", call });
		}
	}
	if (msg.stopReason === "error" || msg.stopReason === "aborted") {
		blocks.push({ role: "error", text: msg.errorMessage || (msg.stopReason === "aborted" ? "Turn aborted" : "Model request failed") });
	}
	// Pi starts execution after the assistant message has finished streaming.
	return blocks.concat(pending);
}

function project(branch: Entry[], full: boolean): Block[] {
	const blocks: Block[] = [];
	const calls = new Map<string, Call>();
	for (const entry of branch) {
		if (entry.type === "custom_message" && (entry.customType === reviewSummaryType || (full && entry.display))) {
			blocks.push({ role: entry.customType === reviewSummaryType ? "review" : entry.customType, text: contentText(entry.content) });
		}
		if (entry.type === "custom" && entry.customType === "strider-worked" && typeof entry.data === "string") {
			blocks.push({ role: "worked", text: entry.data });
		}
		if (full && (entry.type === "compaction" || entry.type === "branch_summary")) {
			blocks.push({ role: entry.type, text: entry.summary });
		}
		if (entry.type !== "message") continue;
		const msg = entry.message;
		if (msg.role === "user") blocks.push({ role: "user", text: displayUserMessage(contentText(msg.content)) });
		if (msg.role === "assistant") blocks.push(...assistantBlocks(msg, calls, full));
		if (full && msg.role === "bashExecution") blocks.push({ role: "bash", text: msg.command + "\n" + msg.output });
		if (msg.role !== "toolResult") continue;
		if (full) {
			blocks.push({ role: msg.toolName + " result", text: resultBody(msg) || "(no text output)" });
		} else {
			const call = calls.get(msg.toolCallId) ?? { id: msg.toolCallId, name: msg.toolName, args: {}, status: "done" };
			if (!calls.has(call.id)) blocks.push({ role: "tool", call });
			finishCall(call, msg, entry.id);
			calls.delete(call.id);
			if (msg.isError) blocks.push({ role: "tool_error" });
		}
	}
	return blocks;
}

export function publishChatHistory(reason: string, ctx: ExtensionContext) {
	if (process.env.STRIDER_LANE !== "main") return;
	const blocks = project(ctx.sessionManager.getBranch(), false);
	ctx.ui.setStatus("strider-chat-history", JSON.stringify({ reason, file: ctx.sessionManager.getSessionFile(), blocks }));
}

// Only an explicit inspection sends retained tool bodies across the editor pipe.
export function registerTranscript(pi: ExtensionAPI) {
	pi.registerCommand("strider_transcript", {
		description: "Inspect the active Strider transcript or a retained tool result",
		handler: async (args, ctx) => {
			const { token, entryId, callId, diffOnly } = JSON.parse(args);
			const branch = ctx.sessionManager.getBranch();
			let title = "Strider transcript", text: string;
			if (entryId || callId) {
				const entry = entryId ? branch.find(e => e.id === entryId) : branch.find(e =>
					e.type === "message" && e.message.role === "toolResult" && e.message.toolCallId === callId);
				if (entry?.type !== "message" || entry.message.role !== "toolResult") {
					ctx.ui.setStatus("strider-transcript-detail", JSON.stringify({ token, error: "This result is outside the active branch" }));
					return;
				}
				const msg = entry.message;
				title = msg.toolName;
				text = diffOnly ? ((msg.details as { diff?: string })?.diff || "") : resultBody(msg);
			} else {
				text = project(branch, true).flatMap(b => "text" in b ? [b.role + "\n" + b.text] : []).join("\n\n");
			}
			ctx.ui.setStatus("strider-transcript-detail", JSON.stringify({ token, title, text }));
		},
	});
	let started: number | undefined;
	pi.on("session_start", () => { started = undefined; });
	pi.on("agent_start", () => { started ??= Date.now(); });
	pi.on("agent_settled", (_event, ctx) => {
		const seconds = started === undefined ? 0 : Math.floor((Date.now() - started) / 1000);
		started = undefined;
		if (process.env.STRIDER_LANE !== "main" || seconds < 10) return;
		const time = seconds < 60 ? seconds + "s" : Math.floor(seconds / 60) + "m " + seconds % 60 + "s";
		const text = "Worked for " + time;
		pi.appendEntry("strider-worked", text);
		ctx.ui.setStatus("strider-worked", text);
	});
}
