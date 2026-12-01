import { publishChatHistory } from "./chat-history.js";
import type { ExtensionAPI } from "@mariozechner/pi-coding-agent";

type Part = { type: "text"; text: string } | { type: "image"; mimeType: string; data: string };
type Imported = { role: "user" | "assistant"; content: Part[] };

// Seed the active branch without submitting a prompt or charging for a turn.
// Mark imported assistant messages as external so Pi applies its normal
// cross-provider conversion when constructing the next model request.
export function registerChatHandoff(pi: ExtensionAPI) {
	pi.registerCommand("strider_handoff", {
		description: "Continue a Strider conversation from another backend",
		handler: async (arg, ctx) => {
			const rows: Imported[] = JSON.parse(arg);
			const result = await ctx.newSession({
				setup: async manager => {
					for (const row of rows) {
						const timestamp = Date.now();
						if (row.role === "user") manager.appendMessage({ role: "user", content: row.content, timestamp });
						else manager.appendMessage({
							role: "assistant", timestamp, content: row.content.filter(p => p.type === "text"),
							api: "openai-responses", provider: "strider", model: "imported", stopReason: "stop",
							usage: { input: 0, output: 0, totalTokens: 0, cacheRead: 0, cacheWrite: 0,
								cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 } },
						});
					}
				},
				withSession: async next => {
					publishChatHistory("new", next);
					next.ui.setStatus("strider-handoff-ready", "ready");
				},
			});
			if (result.cancelled) throw new Error("Pi cancelled the backend switch");
		},
	});
}
