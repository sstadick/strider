import { randomUUID } from "node:crypto";
import { existsSync, linkSync, readFileSync, unlinkSync, writeFileSync } from "node:fs";
import { SessionManager, type ExtensionAPI, type ExtensionCommandContext } from "@mariozechner/pi-coding-agent";

export const reviewSummaryType = "strider-review-summary";

type ReviewNote = { id: string; text: string };

function message(note: ReviewNote) {
	return { customType: reviewSummaryType, content: note.text, details: { id: note.id }, display: true };
}

function previousNote(ctx: ExtensionCommandContext, id: string) {
	return ctx.sessionManager.getBranch().find(entry => entry.type === "custom_message"
		&& entry.customType === reviewSummaryType && (entry.details as { id?: string } | undefined)?.id === id);
}

function acknowledge(ctx: ExtensionCommandContext, id: string) {
	ctx.ui.setStatus(reviewSummaryType, JSON.stringify({ id }));
}

// Pi defers creating a session file until the first user or assistant message.
// Publish its buffered entries atomically before posting a custom-only first turn.
function writeFirstSnapshot(file: string, ctx: ExtensionCommandContext): string {
	const entries = [ctx.sessionManager.getHeader(), ...ctx.sessionManager.getEntries()];
	const snapshot = entries.map(entry => JSON.stringify(entry)).join("\n") + "\n";
	const tmp = file + "." + randomUUID() + ".tmp";
	try {
		writeFileSync(tmp, snapshot, { flag: "wx", mode: 0o600 });
		linkSync(tmp, file);
	} finally {
		if (existsSync(tmp)) unlinkSync(tmp);
	}
	return snapshot;
}

async function reopenForNote(file: string, ctx: ExtensionCommandContext, note: ReviewNote, snapshot?: string) {
	let reopened = false;
	try {
		const result = await ctx.switchSession(file, {
			withSession: async next => {
				reopened = true;
				if (previousNote(next, note.id)) acknowledge(next, note.id);
				else await next.sendMessage(message(note), { triggerTurn: false });
			},
		});
		if (result.cancelled) throw new Error("Pi cancelled opening the review summary");
	} catch (error) {
		if (!reopened && snapshot && readFileSync(file, "utf8") === snapshot) unlinkSync(file);
		throw error;
	}
}

export function registerReviewSummary(pi: ExtensionAPI) {
	pi.registerCommand("strider_review_summary", {
		description: "Add an accepted review to the main chat without starting a turn",
		handler: async (args, ctx) => {
			const note: ReviewNote = JSON.parse(args);
			if (process.env.STRIDER_LANE !== "main" || !note.id || typeof note.text !== "string" || !note.text.trim()) return;
			if (!ctx.isIdle()) {
				ctx.ui.notify("Main chat is busy. Reopen :StriderReviewSummary after the turn finishes.", "warning");
				return;
			}
			const file = ctx.sessionManager.getSessionFile();
			const prior = previousNote(ctx, note.id);
			if (file && !existsSync(file)) {
				await reopenForNote(file, ctx, note, writeFirstSnapshot(file, ctx));
			} else if (prior && file && !SessionManager.open(file).getEntry(prior.id)) {
				// A failed disk append can leave a dangling entry in Pi's in-memory tree.
				await reopenForNote(file, ctx, note);
			} else if (prior) {
				acknowledge(ctx, note.id);
			} else {
				pi.sendMessage(message(note), { triggerTurn: false });
			}
		},
	});
}
