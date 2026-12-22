import { createServer, type Server } from "node:http";
import type { AddressInfo } from "node:net";

/**
 * Stands in for the Anthropic API in tests, speaking its wire format. The
 * server under test is the real one, using the real SDK. Never shipped.
 */
export type Mode = "normal" | "refuse" | "cut" | "unauthorized" | "busy" | "slow" | "truncated";

export class FakeProvider {
  mode: Mode = "normal";
  replyText = "You ask as though the answer were hiding. What would you do with it, if you found it?";
  json: unknown = { memories: [] };
  bodies: any[] = [];
  headers: any[] = [];
  aborted = 0;
  private server: Server;

  constructor() {
    this.server = createServer(async (req, res) => {
      const json = (status: number, body: unknown, headers = {}) => {
        res.writeHead(status, { "content-type": "application/json", ...headers });
        res.end(JSON.stringify(body));
      };
      const failure = (status: number, type: string, headers = {}) =>
        json(status, { type: "error", error: { type, message: type } }, { "x-should-retry": "false", ...headers });
      if (this.mode === "unauthorized") return failure(401, "authentication_error");
      if (this.mode === "busy") return failure(429, "rate_limit_error", { "retry-after": "7" });
      if (req.method === "GET") return json(200, { id: "claude-test", type: "model", display_name: "Test", created_at: "2026-01-01T00:00:00Z" });

      let raw = "";
      for await (const chunk of req) raw += chunk;
      const body = JSON.parse(raw);
      this.bodies.push(body);
      this.headers.push(req.headers);
      const message = (content: unknown[], stop: string | null) => ({
        id: "msg_1", type: "message", role: "assistant", model: body.model, content,
        stop_reason: stop, stop_sequence: null, usage: { input_tokens: 1, output_tokens: 1 },
      });
      if (!body.stream) return json(200, message([{ type: "text", text: JSON.stringify(this.json) }], "end_turn"));

      res.on("close", () => { if (!res.writableFinished) this.aborted++; });
      res.writeHead(200, { "content-type": "text/event-stream" });
      const send = (type: string, data: object) => res.write(`event: ${type}\ndata: ${JSON.stringify({ type, ...data })}\n\n`);
      const pause = (ms: number) => new Promise((r) => setTimeout(r, ms));
      send("message_start", { message: message([], null) });
      if (this.mode === "refuse") {
        send("message_delta", { delta: { stop_reason: "refusal", stop_details: { type: "refusal", category: null } }, usage: { output_tokens: 0 } });
        send("message_stop", {});
        return res.end();
      }
      send("content_block_start", { index: 0, content_block: { type: "text", text: "" } });
      const words = this.replyText.split(/(?<= )/);
      for (const [i, word] of words.entries()) {
        if (this.mode === "cut" && i === 4) return res.destroy();
        send("content_block_delta", { index: 0, delta: { type: "text_delta", text: word } });
        await pause(this.mode === "slow" ? 300 : 2);
      }
      send("content_block_stop", { index: 0 });
      send("message_delta", { delta: { stop_reason: this.mode === "truncated" ? "max_tokens" : "end_turn" }, usage: { output_tokens: 9 } });
      send("message_stop", {});
      res.end();
    });
  }
  async start(): Promise<string> {
    await new Promise<void>((r) => this.server.listen(0, "127.0.0.1", r));
    return `http://127.0.0.1:${(this.server.address() as AddressInfo).port}`;
  }
  stop() {
    this.server.closeAllConnections();
    this.server.close();
  }
}
