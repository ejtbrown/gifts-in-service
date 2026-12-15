import { SecretsManagerClient } from "@aws-sdk/client-secrets-manager";
import { expect, it, vi } from "vitest";
import { readDatabaseSecret } from "../src/lambda.js";

it("requests the specified secret and rejects missing or incomplete role credentials", async () => {
  const role = { username: "fictional_role", password: "fixture" };
  const responses = [
    { SecretString: JSON.stringify(role) },
    {},
    { SecretString: "{}" },
  ];
  const requested: unknown[] = [];
  const handle = vi.fn((request: { body: string | Uint8Array }) => {
    requested.push(JSON.parse(Buffer.from(request.body).toString()) as unknown);
    return Promise.resolve({
      response: {
        statusCode: 200,
        headers: {},
        body: Buffer.from(JSON.stringify(responses.shift())),
      },
    });
  });
  const client = new SecretsManagerClient({
    region: "us-east-1",
    credentials: { accessKeyId: "fixture", secretAccessKey: "fixture" },
    requestHandler: { handle },
  });
  await expect(readDatabaseSecret(client, "fictional-role")).resolves.toEqual(
    role,
  );
  expect(handle.mock.calls[0]?.[0]).toMatchObject({
    hostname: "secretsmanager.us-east-1.amazonaws.com",
    method: "POST",
    headers: { "x-amz-target": "secretsmanager.GetSecretValue" },
  });
  await expect(readDatabaseSecret(client, "missing")).rejects.toThrow(
    "DatabaseSecretStringMissing",
  );
  await expect(readDatabaseSecret(client, "incomplete")).rejects.toThrow(
    "DatabaseSecretInvalid",
  );
  expect(requested).toEqual(
    ["fictional-role", "missing", "incomplete"].map((SecretId) => ({
      SecretId,
    })),
  );
});
