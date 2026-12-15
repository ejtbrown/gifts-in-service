import { SESv2Client } from "@aws-sdk/client-sesv2";
import { expect, it, vi } from "vitest";
import { SesEmailAdapter } from "../src/index.js";

it("serializes SES simple mail and requires a message ID", async () => {
  const handle = vi
    .fn()
    .mockResolvedValueOnce({
      response: {
        statusCode: 200,
        headers: {},
        body: Buffer.from(JSON.stringify({ MessageId: "sent" })),
      },
    })
    .mockResolvedValueOnce({
      response: { statusCode: 200, headers: {}, body: Buffer.from("{}") },
    });
  const region = "us-east-1";
  const client = new SESv2Client({
    region,
    credentials: { accessKeyId: "fixture", secretAccessKey: "fixture" },
    requestHandler: { handle },
  });
  const from = "sender@example.invalid";
  const adapter = new SesEmailAdapter(region, from, "fictional-set", client);
  const message = {
    to: "member@example.invalid",
    subject: "Welcome",
    text: "Hello",
    html: "<p>Hello</p>",
    idempotencyKey: "x".repeat(300),
  };
  await expect(adapter.send(message)).resolves.toEqual({ messageId: "sent" });
  const request = handle.mock.calls[0]?.[0] as { body: string | Uint8Array };
  expect(request).toMatchObject({
    method: "POST",
    hostname: "email.us-east-1.amazonaws.com",
    path: "/v2/email/outbound-emails",
  });
  expect(JSON.parse(Buffer.from(request.body).toString())).toEqual({
    FromEmailAddress: from,
    Destination: { ToAddresses: [message.to] },
    ConfigurationSetName: "fictional-set",
    EmailTags: [{ Name: "IdempotencyKey", Value: "x".repeat(256) }],
    Content: {
      Simple: {
        Subject: { Data: message.subject, Charset: "UTF-8" },
        Body: {
          Text: { Data: message.text, Charset: "UTF-8" },
          Html: { Data: message.html, Charset: "UTF-8" },
        },
      },
    },
  });
  await expect(adapter.send(message)).rejects.toThrow("SesMissingMessageId");
});
