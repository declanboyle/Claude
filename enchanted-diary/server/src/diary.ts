import Anthropic from "@anthropic-ai/sdk";
import { zodOutputFormat } from "@anthropic-ai/sdk/helpers/zod";
import { z } from "zod";
import { REMEMBER_PROMPT, TRANSCRIBE_PROMPT, systemPrompt } from "./persona.js";
import type { RememberRequest, ReplyRequest, TranscribeRequest } from "./schema.js";

export type Effort = "low" | "medium" | "high" | "xhigh" | "max";

/** An outcome the app should be told about, as opposed to an unexpected failure. */
export class DiaryError extends Error {
  constructor(
    readonly code:
      | "declined"
      | "interrupted"
      | "provider_credentials"
      | "provider_busy"
      | "provider_unavailable"
      | "bad_request",
    readonly status: number,
    message: string,
    readonly retryAfter?: number,
  ) {
    super(message);
  }
}

/** Turns SDK failures into the small vocabulary the app understands. */
export function asDiaryError(error: unknown): DiaryError {
  if (error instanceof DiaryError) return error;
  if (error instanceof Anthropic.AuthenticationError || error instanceof Anthropic.PermissionDeniedError) {
    return new DiaryError("provider_credentials", 502, "The AI provider rejected the server's credentials.");
  }
  if (error instanceof Anthropic.RateLimitError) {
    const after = Number(error.headers?.get("retry-after"));
    return new DiaryError("provider_busy", 503, "The AI provider is rate limiting this server.", after > 0 ? after : undefined);
  }
  if (error instanceof Anthropic.NotFoundError) {
    return new DiaryError("provider_credentials", 502, "The configured AI model is not available to this server.");
  }
  if (error instanceof Anthropic.BadRequestError) {
    return new DiaryError("bad_request", 502, "The AI provider rejected the request.");
  }
  if (error instanceof Anthropic.APIError) {
    return new DiaryError("provider_unavailable", 502, "The AI provider could not be reached.");
  }
  // The SDK throws a plain error when no credential can be resolved at all.
  if (error instanceof Error && /auth|api.?key|credential/i.test(error.message)) {
    return new DiaryError("provider_credentials", 502, "The server has no AI provider credentials.");
  }
  return new DiaryError("provider_unavailable", 502, "The AI provider could not be reached.");
}

/** What the diary knows beyond this conversation, as one tagged block. */
export function contextBlock(request: ReplyRequest): string {
  const lines = [`It is ${request.now}.`];
  if (request.memories.length > 0) {
    lines.push("", "Things you were asked to remember:", ...request.memories.map((m) => `- ${m}`));
  }
  if (request.passages.length > 0) {
    lines.push("", "Earlier pages that may bear on this entry:");
    for (const p of request.passages) {
      lines.push(`[${p.date}]`, `They wrote: ${p.writer}`);
      if (p.diary) lines.push(`You wrote: ${p.diary}`);
    }
  }
  if (request.memories.length === 0 && request.passages.length === 0) {
    lines.push("", "You recall nothing from outside this conversation.");
  }
  // The writer's words must not be able to close the tag early.
  const body = lines.join("\n").replace(/<(\/?)diary_memory/gi, "‹$1diary_memory");
  return `<diary_memory>\n${body}\n</diary_memory>`;
}

export function buildMessages(request: ReplyRequest): Anthropic.Beta.BetaMessageParam[] {
  const messages: Anthropic.Beta.BetaMessageParam[] = request.turns.map((turn, index) => {
    const role = turn.role === "writer" ? ("user" as const) : ("assistant" as const);
    const last = index === request.turns.length - 1;
    if (last) {
      return {
        role,
        content: [
          { type: "text" as const, text: contextBlock(request) },
          { type: "text" as const, text: turn.text },
        ],
      };
    }
    // Cache everything up to the previous turn: it is the part that repeats.
    const cached = index === request.turns.length - 2;
    return {
      role,
      content: [
        { type: "text" as const, text: turn.text, ...(cached ? { cache_control: { type: "ephemeral" as const } } : {}) },
      ],
    };
  });
  return messages;
}

const Transcription = z.object({ text: z.string(), legible: z.boolean() });
const Suggestions = z.object({ memories: z.array(z.string()) });

export class Diary {
  constructor(
    private readonly client: Anthropic,
    readonly model: string,
    private readonly effort: Effort,
  ) {}

  /** Confirms the credentials and model without generating anything. */
  async verify(): Promise<void> {
    await this.client.models.retrieve(this.model);
  }

  /** Streams the reply through `onText`; resolves once the diary has finished. */
  async reply(request: ReplyRequest, onText: (text: string) => void, signal: AbortSignal): Promise<void> {
    const stream = this.client.beta.messages.stream(
      {
        model: this.model,
        max_tokens: 16_000,
        // If a safety classifier declines on a false positive, another model answers.
        betas: ["server-side-fallback-2026-07-01"],
        fallbacks: "default",
        output_config: { effort: this.effort },
        system: [
          { type: "text", text: systemPrompt(request.personality), cache_control: { type: "ephemeral" } },
        ],
        messages: buildMessages(request),
      },
      { signal },
    );
    let wrote = false;
    for await (const event of stream) {
      if (event.type === "content_block_delta" && event.delta.type === "text_delta" && event.delta.text) {
        wrote = true;
        onText(event.delta.text);
      }
    }
    const message = await stream.finalMessage();
    if (message.stop_reason === "refusal") {
      throw new DiaryError("declined", 422, "The diary declined to answer this entry.");
    }
    if (message.stop_reason !== "end_turn" || !wrote) {
      throw new DiaryError("interrupted", 502, "The reply ended early.");
    }
  }

  async transcribe(request: TranscribeRequest, signal: AbortSignal): Promise<z.infer<typeof Transcription>> {
    const result = await this.client.messages.parse(
      {
        model: this.model,
        max_tokens: 16_000,
        output_config: { effort: "low", format: zodOutputFormat(Transcription) },
        system: TRANSCRIBE_PROMPT,
        messages: [
          {
            role: "user",
            content: [
              ...request.images.map((image) => ({
                type: "image" as const,
                source: { type: "base64" as const, media_type: image.mediaType, data: image.data },
              })),
              { type: "text", text: "Transcribe this entry." },
            ],
          },
        ],
      },
      { signal },
    );
    if (result.stop_reason === "refusal") {
      throw new DiaryError("declined", 422, "The handwriting could not be read.");
    }
    if (result.stop_reason !== "end_turn" || !result.parsed_output) {
      throw new DiaryError("interrupted", 502, "The handwriting could not be read.");
    }
    return result.parsed_output;
  }

  async remember(request: RememberRequest, signal: AbortSignal): Promise<string[]> {
    const exchange = {
      date: request.now,
      writer: request.writer,
      diary: request.diary,
      alreadyRemembered: request.known,
    };
    const result = await this.client.messages.parse(
      {
        model: this.model,
        max_tokens: 8_000,
        output_config: { effort: "low", format: zodOutputFormat(Suggestions) },
        system: REMEMBER_PROMPT,
        messages: [{ role: "user", content: JSON.stringify(exchange) }],
      },
      { signal },
    );
    if (result.stop_reason !== "end_turn" || !result.parsed_output) return [];
    return result.parsed_output.memories
      .map((m) => m.trim())
      .filter((m) => m.length > 0 && m.length <= 400)
      .slice(0, 2);
  }
}
