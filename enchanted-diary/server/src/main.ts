import Anthropic from "@anthropic-ai/sdk";
import { createApp } from "./app.js";
import { Diary, type Effort } from "./diary.js";

const EFFORTS: Effort[] = ["low", "medium", "high", "xhigh", "max"];

function fail(message: string): never {
  console.error(message);
  process.exit(1);
}

const accessToken = process.env.DIARY_ACCESS_TOKEN ?? "";
if (accessToken.length < 24) {
  fail("Set DIARY_ACCESS_TOKEN to a secret of at least 24 characters, for example the output of: openssl rand -hex 24");
}
const effort = (process.env.DIARY_EFFORT ?? "low") as Effort;
if (!EFFORTS.includes(effort)) fail(`DIARY_EFFORT must be one of: ${EFFORTS.join(", ")}`);

const diary = new Diary(new Anthropic(), process.env.DIARY_MODEL ?? "claude-opus-5-6", effort);
const server = createApp({
  diary,
  accessToken,
  requestsPerMinute: Number(process.env.DIARY_REQUESTS_PER_MINUTE) || 40,
  log: (line) => console.log(line),
});

const port = Number(process.env.PORT) || 8787;
server.listen(port, () => console.log(`The diary is listening on port ${port}.`));

for (const signal of ["SIGINT", "SIGTERM"] as const) {
  process.on(signal, () => {
    server.close(() => process.exit(0));
    setTimeout(() => process.exit(0), 10_000).unref();
  });
}
