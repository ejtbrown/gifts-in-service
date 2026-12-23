import nodemailer from "nodemailer";
import { describe, expect, it } from "vitest";

const transport = nodemailer.createTransport({
  streamTransport: true,
  buffer: true,
});

async function recipients(to: string) {
  const { envelope } = await transport.sendMail({
    from: "no-reply@example.invalid",
    to,
    text: "Recipient test",
  });
  return envelope.to;
}

describe("Nodemailer delivery envelope", () => {
  it.each([
    "fern@outside.invalid (team) moss@example.invalid",
    "Fern <fern@outside.invalid> @example.invalid",
  ])("GHSA-2rr7-3r8j-j22f rejects ambiguous recipient %s", async (to) => {
    expect(await recipients(to)).toEqual([]);
  });

  it.each(["fern . moss@example.invalid", "fern(note).moss@example.invalid"])(
    "GHSA-7j7x-qp4q-rwj3 preserves the full local part of %s",
    async (to) => {
      expect(await recipients(to)).toEqual(["fern.moss@example.invalid"]);
    },
  );

  it("keeps a quoted display name containing @ separate from the mailbox", async () => {
    expect(
      await recipients('"Fern @ Home" <fern.moss@example.invalid>'),
    ).toEqual(["fern.moss@example.invalid"]);
  });
});
