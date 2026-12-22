import { createHash, timingSafeEqual } from "node:crypto";
import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import type { z } from "zod";
import { asDiaryError, type Diary } from "./diary.js";
import { RememberRequest, ReplyRequest, TranscribeRequest } from "./schema.js";

const JSON_LIMIT = 2 * 1024 * 1024;
const IMAGE_LIMIT = 12 * 1024 * 1024;

export interface AppOptions {
  diary: Diary;
  accessToken: string;
  /** Requests allowed per minute, across the whole server: it serves one writer. */
  requestsPerMinute?: number;
  /** Receives one line per request. Never contains diary content. */
  log?: (line: string) => void;
}

class HttpError extends Error {
  constructor(readonly status: number, readonly code: string, message: string, readonly retryAfter?: number) {
    super(message);
  }
}

/** A sliding one-minute window. */
class Window {
  private hits: number[] = [];
  constructor(private readonly limit: number) {}
  private prune(now: number) {
    this.hits = this.hits.filter((t) => now - t < 60_000);
  }
  full(now = Date.now()): boolean {
    this.prune(now);
    return this.hits.length >= this.limit;
  }
  hit(now = Date.now()) {
    this.hits.push(now);
  }
  retryAfter(now = Date.now()): number {
    return Math.max(1, Math.ceil((60_000 - (now - (this.hits[0] ?? now))) / 1000));
  }
}

const digest = (s: string) => createHash("sha256").update(s).digest();

async function readJson<T extends z.ZodType>(req: IncomingMessage, schema: T, limit: number): Promise<z.output<T>> {
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of req) {
    size += (chunk as Buffer).length;
    if (size > limit) throw new HttpError(413, "too_large", "The request is too large.");
    chunks.push(chunk as Buffer);
  }
  let body: unknown;
  try {
    body = JSON.parse(Buffer.concat(chunks).toString("utf8"));
  } catch {
    throw new HttpError(400, "bad_request", "The request is not valid JSON.");
  }
  const parsed = schema.safeParse(body);
  if (!parsed.success) {
    const where = parsed.error.issues[0]?.path.join(".") || "body";
    throw new HttpError(400, "bad_request", `The request is malformed at ${where}.`);
  }
  return parsed.data;
}

export function createApp(options: AppOptions): Server {
  const { diary } = options;
  const log = options.log ?? (() => {});
  const expected = digest(options.accessToken);
  const requests = new Window(options.requestsPerMinute ?? 40);
  const badTokens = new Window(20);
  const inFlight = new Set<string>();

  function authorize(req: IncomingMessage) {
    const given = /^Bearer (.+)$/.exec(req.headers.authorization ?? "")?.[1] ?? "";
    // The correct token always works, so guessing cannot lock the writer out.
    if (timingSafeEqual(digest(given), expected)) return;
    if (badTokens.full()) throw new HttpError(429, "rate_limited", "Too many attempts.", badTokens.retryAfter());
    badTokens.hit();
    throw new HttpError(401, "unauthorized", "The access token is not correct.");
  }

  function sendJson(res: ServerResponse, status: number, body: unknown, retryAfter?: number) {
    res.writeHead(status, {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
      ...(retryAfter ? { "retry-after": String(Math.ceil(retryAfter)) } : {}),
    });
    res.end(JSON.stringify(body));
  }

  async function streamReply(req: IncomingMessage, res: ServerResponse, signal: AbortSignal) {
    const request = await readJson(req, ReplyRequest, JSON_LIMIT);
    if (inFlight.has(request.requestId)) {
      throw new HttpError(409, "duplicate", "This entry is already being answered.");
    }
    inFlight.add(request.requestId);
    let heartbeat: NodeJS.Timeout | undefined;
    const event = (name: string, data: unknown) => {
      if (!res.writableEnded) res.write(`event: ${name}\ndata: ${JSON.stringify(data)}\n\n`);
    };
    try {
      res.writeHead(200, {
        "content-type": "text/event-stream; charset=utf-8",
        "cache-control": "no-store",
        "x-accel-buffering": "no",
      });
      res.write(": open\n\n");
      // Keeps proxies and the app from giving up while the model is thinking.
      heartbeat = setInterval(() => res.write(": waiting\n\n"), 10_000);
      await diary.reply(request, (text) => event("text", { text }), signal);
      event("done", {});
      return "ok";
    } catch (error) {
      const known = asDiaryError(error);
      event("error", { code: known.code, message: known.message, retryAfter: known.retryAfter });
      return known.code;
    } finally {
      clearInterval(heartbeat);
      inFlight.delete(request.requestId);
      res.end();
    }
  }

  async function route(req: IncomingMessage, res: ServerResponse, signal: AbortSignal): Promise<string> {
    const path = new URL(req.url ?? "/", "http://localhost").pathname;
    if (req.method === "GET" && path === "/health") {
      sendJson(res, 200, { ok: true });
      return "ok";
    }
    authorize(req);
    if (requests.full()) {
      throw new HttpError(429, "rate_limited", "Too many requests.", requests.retryAfter());
    }
    requests.hit();
    switch (`${req.method} ${path}`) {
      case "GET /v1/check":
        await diary.verify();
        sendJson(res, 200, { ok: true });
        return "ok";
      case "POST /v1/reply":
        return streamReply(req, res, signal);
      case "POST /v1/transcribe":
        sendJson(res, 200, await diary.transcribe(await readJson(req, TranscribeRequest, IMAGE_LIMIT), signal));
        return "ok";
      case "POST /v1/remember":
        sendJson(res, 200, { memories: await diary.remember(await readJson(req, RememberRequest, JSON_LIMIT), signal) });
        return "ok";
      default:
        throw new HttpError(404, "not_found", "There is nothing here.");
    }
  }

  const server = createServer(async (req, res) => {
    const started = Date.now();
    const abort = new AbortController();
    // The writer closed the app or gave up: stop paying for the answer.
    res.on("close", () => {
      if (!res.writableFinished) abort.abort();
    });
    let outcome: string;
    try {
      outcome = await route(req, res, abort.signal);
    } catch (error) {
      const known = error instanceof HttpError ? error : asDiaryError(error);
      outcome = known.code;
      if (!res.headersSent) {
        if (known instanceof HttpError && known.status === 413) res.setHeader("connection", "close");
        sendJson(res, known.status, { error: { code: known.code, message: known.message } }, known.retryAfter);
      } else {
        res.end();
      }
    }
    const path = (req.url ?? "").split("?")[0]?.slice(0, 60);
    log(`${req.method} ${path} ${outcome} ${Date.now() - started}ms`);
  });
  server.headersTimeout = 15_000;
  server.requestTimeout = 60_000;
  return server;
}

