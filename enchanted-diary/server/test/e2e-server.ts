/**
 * Runs the real server against the fake provider, for the iPad UI tests.
 * PUT /mode?name=<mode> on the control port switches provider behaviour.
 */
import { createServer } from "node:http";
import Anthropic from "@anthropic-ai/sdk";
import { createApp } from "../src/app.js";
import { Diary } from "../src/diary.js";
import { FakeProvider, type Mode } from "./fakeProvider.js";

const provider = new FakeProvider();
const upstream = await provider.start();
provider.json = { text: "Tell me", legible: true, memories: ["You are testing an old book."] };
const diary = new Diary(new Anthropic({ apiKey: "test", baseURL: upstream, maxRetries: 0 }), "claude-test", "low");
createApp({ diary, accessToken: "ui-test-token-ui-test-token", requestsPerMinute: 10_000, log: console.log }).listen(8787, "127.0.0.1");
createServer((req, res) => {
  const url = new URL(req.url ?? "/", "http://x");
  if (url.pathname === "/mode") provider.mode = url.searchParams.get("name") as Mode;
  if (url.pathname === "/reply") provider.replyText = url.searchParams.get("text")!;
  // What the model was last shown, so a test can prove what reached it.
  res.end(JSON.stringify(provider.bodies.findLast((b) => b.stream) ?? {}));
}).listen(8788, "127.0.0.1");
console.log("ready");
