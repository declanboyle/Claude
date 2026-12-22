import { z } from "zod";

const text = (max: number) => z.string().trim().min(1).max(max);

export const Personality = z.object({
  name: z.string().trim().max(40).default(""),
  temperament: z
    .enum(["balanced", "gentle", "challenging", "playful", "scholarly"])
    .default("balanced"),
  guidance: z.string().trim().max(600).default(""),
});
export type Personality = z.infer<typeof Personality>;

export const ReplyRequest = z.object({
  requestId: z.uuid(),
  /** The writer's local date and time, already formatted for reading. */
  now: text(80),
  personality: Personality,
  /** This conversation, oldest first. The last turn is the entry to answer. */
  turns: z
    .array(z.object({ role: z.enum(["writer", "diary"]), text: text(20_000) }))
    .min(1)
    .max(400)
    .refine((t) => t[0]?.role === "writer", "must begin with the writer")
    .refine((t) => t.at(-1)?.role === "writer", "must end with the writer"),
  memories: z.array(text(400)).max(200).default([]),
  passages: z
    .array(z.object({ date: text(80), writer: text(8_000), diary: z.string().max(8_000).default("") }))
    .max(20)
    .default([]),
});
export type ReplyRequest = z.infer<typeof ReplyRequest>;

export const TranscribeRequest = z.object({
  /** One PNG or JPEG per page of the entry, in reading order. */
  images: z
    .array(
      z.object({
        mediaType: z.enum(["image/png", "image/jpeg"]),
        data: z.string().min(1).regex(/^[A-Za-z0-9+/]+={0,2}$/, "not base64"),
      }),
    )
    .min(1)
    .max(6),
});
export type TranscribeRequest = z.infer<typeof TranscribeRequest>;

export const RememberRequest = z.object({
  writer: text(20_000),
  diary: text(20_000),
  now: text(80),
  known: z.array(text(400)).max(400).default([]),
});
export type RememberRequest = z.infer<typeof RememberRequest>;

