import { exportJWK, generateKeyPair, SignJWT } from "jose";
import { expect, it, vi } from "vitest";
import { CognitoStaffTokenVerifier } from "../src/staff-auth.js";

it("verifies Cognito ID tokens against the issuer's cached RSA key set", async () => {
  const issuer = "https://cognito-idp.us-east-1.amazonaws.com/fictional-pool";
  const clientId = "fictional-client";
  const { privateKey, publicKey } = await generateKeyPair("RS256");
  const key = { ...(await exportJWK(publicKey)), kid: "fixture", alg: "RS256" };
  const fetchKeys = vi
    .spyOn(globalThis, "fetch")
    .mockImplementation(() => Promise.resolve(Response.json({ keys: [key] })));
  try {
    const verifier = new CognitoStaffTokenVerifier({
      region: "us-east-1",
      userPoolId: "fictional-pool",
      clientId,
    });
    const sign = (claims = {}, signer = privateKey, kid = key.kid) =>
      new SignJWT({
        iss: issuer,
        aud: clientId,
        sub: "fixture",
        token_use: "id",
        "cognito:groups": ["gis-staff", 1],
        exp: Math.floor(Date.now() / 1000) + 300,
        ...claims,
      })
        .setProtectedHeader({ alg: "RS256", kid })
        .sign(signer);
    await expect(verifier.verify(await sign())).resolves.toEqual({
      subject: "fixture",
      groupNames: ["gis-staff"],
    });
    const target = fetchKeys.mock.calls[0]?.[0];
    expect(target instanceof Request ? target.url : target?.toString()).toBe(
      issuer + "/.well-known/jwks.json",
    );
    for (const claims of [
      { iss: "https://other.invalid" },
      { aud: "another" },
      { exp: 1 },
    ]) {
      await expect(verifier.verify(await sign(claims))).rejects.toMatchObject({
        code: claims.exp
          ? "ERR_JWT_EXPIRED"
          : "ERR_JWT_CLAIM_VALIDATION_FAILED",
      });
    }
    await expect(
      verifier.verify(await sign({ token_use: "access" })),
    ).rejects.toThrow("CognitoIdTokenInvalid");
    const other = await generateKeyPair("RS256");
    await expect(
      verifier.verify(await sign({}, other.privateKey)),
    ).rejects.toMatchObject({ code: "ERR_JWS_SIGNATURE_VERIFICATION_FAILED" });
    await expect(
      verifier.verify(await sign({}, privateKey, "unknown")),
    ).rejects.toMatchObject({ code: "ERR_JWKS_NO_MATCHING_KEY" });
    expect(fetchKeys).toHaveBeenCalledTimes(1);
  } finally {
    fetchKeys.mockRestore();
  }
});
