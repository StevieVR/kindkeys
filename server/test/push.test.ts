// The Firebase sender, against a pretend Google:  node --test test/push.test.ts
import { test } from "node:test";
import assert from "node:assert/strict";
import { generateKeyPairSync, createVerify } from "node:crypto";
import { fcm } from "../src/push.ts";

// A key made just for this test.
const { privateKey, publicKey } = generateKeyPairSync("rsa", { modulusLength: 2048 });
const account = JSON.stringify({
  project_id: "test-project", client_email: "sender@test-project.iam.gserviceaccount.com",
  private_key: privateKey.export({ type: "pkcs8", format: "pem" }), token_uri: "https://oauth2.test/token",
});

test("signs in to Google with the service account, then sends a high-priority wake-up", async () => {
  const calls: { url: string; init: RequestInit }[] = [];
  let answer = { status: 200, body: "{}" };
  const fake = (async (url: string, init: RequestInit) => {
    calls.push({ url, init });
    if (url === "https://oauth2.test/token") return new Response(JSON.stringify({ access_token: "ya29.test", expires_in: 3600 }));
    return new Response(answer.body, { status: answer.status });
  }) as typeof fetch;
  const push = fcm(account, fake)!;
  assert.equal(await push.send("phone-1", { kind: "sync", why: "lock" }), "ok");

  // The sign-in: a JWT signed with the account's key, for Firebase messaging only.
  const form = new URLSearchParams(String(calls[0].init.body));
  assert.equal(form.get("grant_type"), "urn:ietf:params:oauth:grant-type:jwt-bearer");
  const [h, c, sig] = form.get("assertion")!.split(".");
  const claims = JSON.parse(Buffer.from(c, "base64url").toString());
  assert.equal(JSON.parse(Buffer.from(h, "base64url").toString()).alg, "RS256");
  assert.equal(claims.iss, "sender@test-project.iam.gserviceaccount.com");
  assert.equal(claims.scope, "https://www.googleapis.com/auth/firebase.messaging");
  assert.equal(claims.aud, "https://oauth2.test/token");
  assert.ok(createVerify("RSA-SHA256").update(`${h}.${c}`).verify(publicKey, Buffer.from(sig, "base64url")));

  // The message: only "check in", high priority, to the project's send address.
  assert.equal(calls[1].url, "https://fcm.googleapis.com/v1/projects/test-project/messages:send");
  assert.equal((calls[1].init.headers as Record<string, string>).Authorization, "Bearer ya29.test");
  assert.deepEqual(JSON.parse(String(calls[1].init.body)), {
    message: { token: "phone-1", data: { kind: "sync", why: "lock" }, android: { priority: "HIGH", ttl: "60s" } },
  });

  // Google's sign-in is reused for the next one.
  assert.equal(await push.send("phone-2", { kind: "sync", why: "ring" }), "ok");
  assert.equal(calls.length, 3);

  // A parent's "check alerts now": kept for an hour if the phone is offline, a newer one replacing an older one.
  assert.equal(await push.send("parent-1", { kind: "alerts" }, { ttl: 3600, collapse: "alerts" }), "ok");
  assert.deepEqual(JSON.parse(String(calls[3].init.body)), {
    message: { token: "parent-1", data: { kind: "alerts" }, android: { priority: "HIGH", ttl: "3600s", collapse_key: "alerts" } },
  });

  // A phone that uninstalled the app is "gone"; other trouble is just "failed".
  answer = { status: 404, body: JSON.stringify({ error: { status: "NOT_FOUND", details: [{ errorCode: "UNREGISTERED" }] } }) };
  assert.equal(await push.send("phone-3", { kind: "sync", why: "x" }), "gone");
  answer = { status: 503, body: "busy" };
  assert.equal(await push.send("phone-4", { kind: "sync", why: "x" }), "failed");
});

test("nothing is set up without a valid key", () => {
  assert.equal(fcm(undefined), undefined);
  assert.equal(fcm("not json"), undefined);
  assert.equal(fcm(JSON.stringify({ project_id: "x" })), undefined);
});
