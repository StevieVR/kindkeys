// Tests of the whole server API, against an in-memory database:  node --test test/api.test.ts
import { test } from "node:test";
import assert from "node:assert/strict";
import { DatabaseSync } from "node:sqlite";
import { readFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { handle, ipKey, MAIL_PER_DAY, purge, weeklyEmails } from "../src/app.ts";
import type { GoogleUser } from "../src/app.ts";
import { migrate, syncDb } from "../src/db.ts";

const MIN = 60_000, DAY = 86_400_000;
/** What the test "not a robot" check accepts. */
const HUMAN = "passed-the-check";

function server(noPepper = false) {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec("PRAGMA foreign_keys = ON");
  migrate(sqlite, (name) => readFileSync(new URL("../migrations/" + name, import.meta.url), "utf8"));
  const db = syncDb(sqlite);
  const clock = { now: Date.UTC(2026, 11, 6, 12) };
  const sent: { to: string; subject: string; text: string; html?: string; headers?: Record<string, string> }[] = []; // the emails the server sent
  const pushed: { token: string; data: Record<string, string> }[] = []; // the wake-ups sent to phones
  const pending: Promise<unknown>[] = []; // work done after answering
  const gone = new Set<string>(); // push addresses Firebase says no longer work
  const googleUsers: Record<string, GoogleUser> = {}; // who each made-up Google code is
  async function call(method: string, path: string, body?: unknown, token?: string, ip = "10.0.0.1") {
    const headers: Record<string, string> = { "Content-Type": "application/json" };
    if (token) headers.Authorization = "Bearer " + token;
    const r = await handle(new Request("https://rethink.test" + path, {
      method, headers, body: body === undefined ? undefined : JSON.stringify(body),
    }), { db, now: clock.now, ip, captcha: { siteKey: "test-site-key", verify: async (t) => t === HUMAN },
      mail: { send: async (to, subject, text, html, headers) => { sent.push({ to, subject, text, html, headers }); return true } },
      push: { send: async (t, data) => { pushed.push({ token: t, data }); return gone.has(t) ? "gone" : "ok" } },
      google: { clientId: "test-client", exchange: async (code, uri) => uri === "https://rethink.test/v1/auth/google/callback" ? googleUsers[code] ?? null : null },
      pepper: noPepper ? undefined : "test-pepper", later: (p) => { pending.push(p) } });
    assert.ok(r, `${path} isn't an API path`);
    const json = (r.headers.get("Content-Type") ?? "").includes("json");
    return { status: r.status, location: r.headers.get("Location"), body: (json ? await r.json() : new Uint8Array(await r.arrayBuffer())) as any };
  }
  /** A request that isn't JSON (a form, or a mail app's one-tap Unsubscribe), answered as it comes. */
  async function raw(method: string, path: string, body?: string) {
    const r = await handle(new Request("https://rethink.test" + path, {
      method, headers: body ? { "Content-Type": "application/x-www-form-urlencoded" } : {}, body,
    }), { db, now: clock.now, ip: "10.0.0.1", mail: { send: async () => true }, later: (p) => { pending.push(p) } });
    assert.ok(r, `${path} isn't an API path`);
    return r;
  }
  /** Waits for what the server does after answering (sending wake-ups). */
  const settle = async () => { while (pending.length) await pending.shift(); };
  return { call, raw, db, clock, sent, pushed, gone, settle, googleUsers };
}

/** Makes an account as the apps do: a code by email, then the account with it. The email isn't kept in s.sent. */
async function signUp(s: ReturnType<typeof server>, body: Record<string, unknown>) {
  body = { acceptTerms: true, ...body };
  const asked = await s.call("POST", "/v1/auth/signup/code", body);
  if (asked.status !== 200) return asked;
  const code = s.sent.pop()!.subject.slice(0, 6);
  return s.call("POST", "/v1/auth/signup", { ...body, code });
}

async function parentWithChild(s: ReturnType<typeof server>, email = "parent@example.com") {
  const up = await signUp(s, { email, password: "correct horse", name: "Sam Parent" });
  assert.equal(up.status, 201, JSON.stringify(up.body));
  const token = up.body.token as string;
  const child = await s.call("POST", "/v1/children", { name: "Alex", birthYear: 2014 }, token);
  assert.equal(child.status, 201);
  assert.equal(up.body.recoveryKey, undefined); // no recovery keys: a forgotten password gets an emailed code
  return { token, childId: child.body.child.id as string };
}

async function linkedPhone(s: ReturnType<typeof server>, token: string, childId: string, how: "code" | "qr" = "code") {
  const link = await s.call("POST", `/v1/children/${childId}/links`, {}, token);
  assert.equal(link.status, 201);
  assert.match(link.body.code, /^\d{6}$/);
  assert.match(link.body.url, /^rethink:\/\/link\?server=https%3A%2F%2Frethink\.test&code=\d{6}&secret=/);
  const secret = new URL(link.body.url).searchParams.get("secret");
  const claim = await s.call("POST", "/v1/link/claim",
    how === "code" ? { code: link.body.code, deviceName: "Alex's iPhone", platform: "ios", model: "iPhone17,1" }
      : { secret, deviceName: "Alex's Pixel", platform: "android" });
  assert.equal(claim.status, 201, JSON.stringify(claim.body));
  assert.equal(claim.body.child.name, "Alex");
  assert.deepEqual(claim.body.parents, ["Sam Parent"]);
  // The phone waits; the parent sees it and approves.
  assert.equal((await s.call("GET", `/v1/link/claim/${claim.body.claimId}`, undefined, claim.body.claimToken)).body.status, "waiting");
  const seen = await s.call("GET", `/v1/links/${link.body.id}`, undefined, token);
  assert.equal(seen.body.link.status, "claimed");
  const feed = await s.call("GET", "/v1/feed?after=0", undefined, token);
  assert.equal(feed.body.links.length, 1);
  const approved = await s.call("POST", `/v1/links/${link.body.id}/approve`, {}, token);
  assert.equal(approved.status, 200);
  const done = await s.call("GET", `/v1/link/claim/${claim.body.claimId}`, undefined, claim.body.claimToken);
  assert.equal(done.body.status, "approved");
  assert.match(done.body.deviceToken, /^d_/);
  // The token is handed over once only.
  assert.equal((await s.call("GET", `/v1/link/claim/${claim.body.claimId}`, undefined, claim.body.claimToken)).status, 410);
  return { deviceToken: done.body.deviceToken as string, deviceId: done.body.device.id as string };
}

test("sign up, sign in, sign out", async () => {
  const s = server();
  const { token } = await parentWithChild(s);
  const me = await s.call("GET", "/v1/me", undefined, token);
  assert.equal(me.body.me.name, "Sam Parent");
  assert.equal((await s.call("GET", "/v1/family", undefined, token)).body.family.name, "Sam's Family");
  assert.equal((await signUp(s, { email: "PARENT@example.com", password: "another one", name: "X" })).status, 409);
  assert.equal((await signUp(s, { email: "nope", password: "another one", name: "X" })).status, 400);
  assert.equal((await signUp(s, { email: "a@b.co", password: "short", name: "X" })).status, 400);
  // Easily guessed passwords aren't allowed.
  for (const easy of ["password123", "12345678", "Qwertyuiop", "aaaaaaaaaa", "someone@example.com", "someone1"]) {
    const r = await signUp(s, { email: easy.includes("@") ? easy : `${easy === "someone1" ? "someone1" : "x" + easy.length}@example.com`, password: easy, name: "X" });
    assert.equal(r.status, 400, easy);
    assert.match(r.body.error, /too easy/);
  }
  assert.equal((await s.call("POST", "/v1/auth/signin", { email: "parent@example.com", password: "wrong password" })).status, 401);
  const again = await s.call("POST", "/v1/auth/signin", { email: "Parent@Example.com", password: "correct horse" });
  assert.equal(again.status, 200);
  await s.call("POST", "/v1/auth/signout", {}, again.body.token);
  assert.equal((await s.call("GET", "/v1/me", undefined, again.body.token)).status, 401);
  assert.equal((await s.call("GET", "/v1/me", undefined, token)).status, 200);
  assert.equal((await s.call("GET", "/v1/me")).status, 401);
});

test("a parent's passcode carries over to the next phone they sign in on", async () => {
  const s = server();
  const { token } = await parentWithChild(s);
  assert.equal((await s.call("GET", "/v1/me", undefined, token)).body.me.passcodeVersion, 0);
  assert.equal((await s.call("POST", "/v1/me/passcode/check", { passcode: "4821" }, token)).status, 404); // none yet
  for (const bad of ["123", "12345", "12a4", 1234]) {
    assert.equal((await s.call("PUT", "/v1/me/passcode", { passcode: bad }, token)).status, 400, String(bad));
  }
  const set = await s.call("PUT", "/v1/me/passcode", { passcode: "4821" }, token);
  assert.equal(set.status, 200);
  assert.equal(set.body.version, 1);
  // Only a keyed, salted hash is kept.
  const row = (await s.db.first("SELECT passcode_hash FROM parents")) as any;
  assert.ok(!String(row.passcode_hash).includes("4821"));
  assert.match(String(row.passcode_hash), /^pbkdf2\$/);
  // Another phone: signed in, it sees there's one, and checks what's typed.
  s.clock.now += 2 * MIN;
  const other = (await s.call("POST", "/v1/auth/signin", { email: "parent@example.com", password: "correct horse" })).body.token;
  assert.equal((await s.call("GET", "/v1/me", undefined, other)).body.me.passcodeVersion, 1);
  assert.equal((await s.call("GET", "/v1/family", undefined, other)).body.me.passcodeVersion, 1);
  assert.equal((await s.call("POST", "/v1/me/passcode/check", { passcode: "1111" }, other)).status, 403);
  const right = await s.call("POST", "/v1/me/passcode/check", { passcode: "4821" }, other);
  assert.equal(right.status, 200);
  assert.deepEqual(right.body, { ok: true, version: 1 });
  // Changed there: the first phone sees a newer version, and the old passcode no longer works.
  assert.equal((await s.call("PUT", "/v1/me/passcode", { passcode: "7395" }, other)).body.version, 2);
  assert.equal((await s.call("GET", "/v1/me", undefined, token)).body.me.passcodeVersion, 2);
  assert.equal((await s.call("POST", "/v1/me/passcode/check", { passcode: "4821" }, token)).status, 403);
  assert.equal((await s.call("POST", "/v1/me/passcode/check", { passcode: "7395" }, token)).status, 200);
  // Ten wrong in an hour: no more tries, even the right one, until the hour's up.
  for (let i = 0; i < 8; i++) assert.equal((await s.call("POST", "/v1/me/passcode/check", { passcode: "0000" }, token)).status, 403);
  assert.equal((await s.call("POST", "/v1/me/passcode/check", { passcode: "7395" }, token)).status, 429);
  s.clock.now += 61 * MIN;
  assert.equal((await s.call("POST", "/v1/me/passcode/check", { passcode: "7395" }, token)).status, 200);
  // Not signed in: nothing.
  assert.equal((await s.call("POST", "/v1/me/passcode/check", { passcode: "7395" })).status, 401);
});

test("without the passcode secret, passcodes stay on each phone", async () => {
  const s = server(true);
  const { token } = await parentWithChild(s);
  assert.equal((await s.call("PUT", "/v1/me/passcode", { passcode: "4821" }, token)).status, 503);
  assert.equal((await s.call("POST", "/v1/me/passcode/check", { passcode: "4821" }, token)).status, 503);
  assert.equal((await s.call("GET", "/v1/me", undefined, token)).body.me.passcodeVersion, 0);
});

test("password guessing needs the robot check after three tries, then waits", async () => {
  const s = server();
  await parentWithChild(s);
  const signIn = (password: string, captcha?: string) => {
    s.clock.now += 15_000; // slower than "too quick"
    return s.call("POST", "/v1/auth/signin", { email: "parent@example.com", password, captcha });
  };
  for (let i = 0; i < 3; i++) assert.equal((await signIn("guess " + i)).status, 401);
  const ask = await signIn("correct horse");
  assert.equal(ask.status, 428);
  assert.equal(ask.body.captcha, "test-site-key");
  assert.equal((await signIn("correct horse", "made-up answer")).status, 428);
  for (let i = 3; i < 10; i++) assert.equal((await signIn("guess " + i, HUMAN)).status, 401);
  // Ten wrong: even the right password with the check waits now.
  assert.equal((await signIn("correct horse", HUMAN)).status, 429);
  s.clock.now += 16 * MIN;
  assert.equal((await signIn("correct horse")).status, 200);
});

test("the right password clears the wrong ones before it", async () => {
  const s = server();
  await parentWithChild(s);
  const signIn = (password: string, captcha?: string) => {
    s.clock.now += 15_000;
    return s.call("POST", "/v1/auth/signin", { email: "parent@example.com", password, captcha });
  };
  for (let i = 0; i < 3; i++) await signIn("guess " + i);
  assert.equal((await signIn("correct horse", HUMAN)).status, 200);
  assert.equal((await signIn("one more guess")).status, 401);
});

test("trying too quickly waits a minute, right or wrong", async () => {
  const s = server();
  await parentWithChild(s);
  const signIn = () => s.call("POST", "/v1/auth/signin", { email: "parent@example.com", password: "correct horse" });
  for (let i = 0; i < 5; i++) assert.equal((await signIn()).status, 200);
  const slow = await signIn();
  assert.equal(slow.status, 429);
  assert.match(slow.body.error, /too quick/);
  s.clock.now += MIN + 1;
  assert.equal((await signIn()).status, 200);
});

test("a signed-in parent's password, asked again, is limited too", async () => {
  const s = server();
  const { token } = await parentWithChild(s);
  const change = (current: string, captcha?: string) => {
    s.clock.now += 15_000;
    return s.call("POST", "/v1/me/password", { current, password: "a brand new password", captcha }, token);
  };
  for (let i = 0; i < 3; i++) assert.equal((await change("guess " + i)).status, 403);
  assert.equal((await change("correct horse")).status, 428);
  assert.equal((await change("correct horse", HUMAN)).status, 200);
});

test("a forgotten password: an emailed code resets it and signs out everywhere", async () => {
  const s = server();
  const { token } = await parentWithChild(s);
  const email = "parent@example.com";
  assert.equal((await s.call("POST", "/v1/auth/reset", { email })).status, 200);
  assert.equal(s.sent.length, 1);
  assert.equal(s.sent[0].to, email);
  const code = s.sent[0].subject.match(/^(\d{6}) is your ReThink code$/)?.[1];
  assert.ok(code, s.sent[0].subject);
  assert.match(s.sent[0].text, /Hi Sam,/);
  const wrong = code === "000000" ? "111111" : "000000";
  const bad = await s.call("POST", "/v1/auth/reset/confirm", { email, code: wrong, newPassword: "new password" });
  assert.equal(bad.status, 401);
  assert.match(bad.body.error, /isn't right/);
  const r = await s.call("POST", "/v1/auth/reset/confirm", { email, code: code.slice(0, 3) + " " + code.slice(3), newPassword: "new password" });
  assert.equal(r.status, 200, JSON.stringify(r.body));
  assert.equal(r.body.me.email, email);
  assert.equal((await s.call("GET", "/v1/me", undefined, token)).status, 401);
  assert.equal((await s.call("GET", "/v1/me", undefined, r.body.token)).status, 200);
  assert.equal((await s.call("POST", "/v1/auth/signin", { email, password: "new password" })).status, 200);
  // A code works once.
  assert.equal((await s.call("POST", "/v1/auth/reset/confirm", { email, code, newPassword: "third password" })).status, 401);
});

test("reset codes: no account gets the same answer, codes run out, and guesses are limited", async () => {
  const s = server();
  await parentWithChild(s);
  const email = "parent@example.com";
  // Nobody can find out who has an account: the same answer, and no email.
  const none = await s.call("POST", "/v1/auth/reset", { email: "nobody@example.com" });
  assert.equal(none.status, 200);
  assert.equal(s.sent.length, 0);
  // A code runs out after 15 minutes.
  await s.call("POST", "/v1/auth/reset", { email });
  const old = s.sent.at(-1)!.subject.slice(0, 6);
  s.clock.now += 16 * MIN;
  const late = await s.call("POST", "/v1/auth/reset/confirm", { email, code: old, newPassword: "new password" });
  assert.equal(late.status, 401);
  assert.match(late.body.error, /run out/);
  // Five wrong tries use a code up, even the right one after them.
  await s.call("POST", "/v1/auth/reset", { email, captcha: HUMAN });
  const code = s.sent.at(-1)!.subject.slice(0, 6);
  const wrong = code === "000000" ? "111111" : "000000";
  for (let i = 0; i < 5; i++) {
    s.clock.now += 15_000;
    await s.call("POST", "/v1/auth/reset/confirm", { email, code: wrong, newPassword: "new password", captcha: HUMAN });
  }
  s.clock.now += 15_000;
  const used = await s.call("POST", "/v1/auth/reset/confirm", { email, code, newPassword: "new password", captcha: HUMAN });
  assert.equal(used.status, 401);
  assert.match(used.body.error, /run out/);
  // Asking for codes again and again needs the robot check, then stops.
  s.clock.now += 2 * 60 * MIN;
  for (let i = 0; i < 2; i++) { s.clock.now += 15_000; assert.equal((await s.call("POST", "/v1/auth/reset", { email })).status, 200); }
  s.clock.now += 15_000;
  assert.equal((await s.call("POST", "/v1/auth/reset", { email })).status, 428);
});

test("a new account: an emailed code shows the email is theirs", async () => {
  const s = server();
  const body = { email: "New.Parent@Example.com", password: "correct horse", name: "Sam Parent", acceptTerms: true };
  const email = "new.parent@example.com";
  // What's wrong is said before any email is sent, starting with agreeing to the terms.
  assert.match((await s.call("POST", "/v1/auth/signup/code", { ...body, acceptTerms: undefined })).body.error, /Terms of Service/);
  assert.equal((await s.call("POST", "/v1/auth/signup/code", { ...body, email: "nope" })).status, 400);
  assert.match((await s.call("POST", "/v1/auth/signup/code", { ...body, password: "password123" })).body.error, /too easy/);
  assert.equal(s.sent.length, 0);
  // Without a code, no account.
  assert.equal((await s.call("POST", "/v1/auth/signup", body)).status, 400);
  assert.equal((await s.call("POST", "/v1/auth/signup/code", body)).status, 200);
  assert.equal(s.sent.length, 1);
  assert.equal(s.sent[0].to, email);
  const code = s.sent[0].subject.match(/^(\d{6}) is your ReThink code$/)?.[1];
  assert.ok(code, s.sent[0].subject);
  assert.match(s.sent[0].text, /Hi Sam,/);
  assert.match(s.sent[0].text, /creating your ReThink account/);
  const wrong = code === "000000" ? "111111" : "000000";
  const bad = await s.call("POST", "/v1/auth/signup", { ...body, code: wrong });
  assert.equal(bad.status, 401);
  assert.match(bad.body.error, /isn't right/);
  assert.equal((await s.call("POST", "/v1/auth/signin", { email, password: "correct horse" })).status, 401);
  const up = await s.call("POST", "/v1/auth/signup", { ...body, code: code.slice(0, 3) + " " + code.slice(3) });
  assert.equal(up.status, 201, JSON.stringify(up.body));
  assert.equal(up.body.me.email, email);
  assert.equal((await s.call("GET", "/v1/me", undefined, up.body.token)).status, 200);
  assert.equal((await s.call("POST", "/v1/auth/signin", { email, password: "correct horse" })).status, 200);
  // A code works once, and a taken email gets no code.
  assert.equal((await s.call("POST", "/v1/auth/signup", { ...body, code })).status, 409);
  assert.equal((await s.call("POST", "/v1/auth/signup/code", body)).status, 409);
  assert.equal(s.sent.length, 1);
  // Only the email the code went to: the code for one email doesn't make an account for another.
  const other = { ...body, email: "other@example.com" };
  await s.call("POST", "/v1/auth/signup/code", other);
  const otherCode = s.sent.at(-1)!.subject.slice(0, 6);
  assert.equal((await s.call("POST", "/v1/auth/signup", { ...body, email: "third@example.com", code: otherCode })).status, 401);
});

test("sign-up codes run out, and guesses are limited", async () => {
  const s = server();
  const body = { email: "parent@example.com", password: "correct horse", name: "Sam Parent", acceptTerms: true };
  // A code runs out after 15 minutes.
  await s.call("POST", "/v1/auth/signup/code", body);
  const old = s.sent.at(-1)!.subject.slice(0, 6);
  s.clock.now += 16 * MIN;
  const late = await s.call("POST", "/v1/auth/signup", { ...body, code: old });
  assert.equal(late.status, 401);
  assert.match(late.body.error, /run out/);
  // Five wrong tries use a code up, even the right one after them.
  await s.call("POST", "/v1/auth/signup/code", { ...body, captcha: HUMAN });
  const code = s.sent.at(-1)!.subject.slice(0, 6);
  const wrong = code === "000000" ? "111111" : "000000";
  for (let i = 0; i < 5; i++) {
    s.clock.now += 15_000;
    await s.call("POST", "/v1/auth/signup", { ...body, code: wrong, captcha: HUMAN });
  }
  s.clock.now += 15_000;
  const used = await s.call("POST", "/v1/auth/signup", { ...body, code, captcha: HUMAN });
  assert.equal(used.status, 401);
  assert.match(used.body.error, /run out/);
  // Asking for codes again and again needs the robot check, then stops.
  s.clock.now += 2 * 60 * MIN;
  for (let i = 0; i < 2; i++) { s.clock.now += 15_000; assert.equal((await s.call("POST", "/v1/auth/signup/code", body)).status, 200); }
  s.clock.now += 15_000;
  assert.equal((await s.call("POST", "/v1/auth/signup/code", body)).status, 428);
  // A code still waiting is gone once it's run out.
  await purge(s.db, s.clock.now + 16 * MIN);
  assert.equal(await s.db.first("SELECT 1 FROM signup_codes"), null);
});

test("without email set up, new accounts can't be made", async () => {
  const sqlite = new DatabaseSync(":memory:");
  migrate(sqlite, (name) => readFileSync(new URL("../migrations/" + name, import.meta.url), "utf8"));
  const r = await handle(new Request("https://rethink.test/v1/auth/signup/code", {
    method: "POST", headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ email: "parent@example.com", password: "correct horse", name: "Sam", acceptTerms: true }),
  }), { db: syncDb(sqlite), ip: "10.0.0.1", captcha: { siteKey: "k", verify: async () => true } });
  assert.equal(r!.status, 503);
});

test("without email set up, a reset says so", async () => {
  const sqlite = new DatabaseSync(":memory:");
  migrate(sqlite, (name) => readFileSync(new URL("../migrations/" + name, import.meta.url), "utf8"));
  const r = await handle(new Request("https://rethink.test/v1/auth/reset", {
    method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ email: "parent@example.com" }),
  }), { db: syncDb(sqlite), ip: "10.0.0.1", captcha: { siteKey: "k", verify: async () => true } });
  assert.equal(r!.status, 503);
});

test("linking a phone with the code or the QR code, approved by the parent", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const a = await linkedPhone(s, token, childId, "code");
  const b = await linkedPhone(s, token, childId, "qr");
  const fam = await s.call("GET", "/v1/family", undefined, token);
  assert.deepEqual(fam.body.children[0].devices.map((d: any) => d.name), ["Alex's iPhone", "Alex's Pixel"]);
  const check = await s.call("POST", "/v1/device/checkin", { policyVersion: 0, timezone: "Europe/London" }, a.deviceToken);
  assert.equal(check.status, 200);
  assert.equal(check.body.child.name, "Alex");
  assert.equal(check.body.policy.keyboard.alerts, true);
  assert.equal(b.deviceId.length, 18);
});

test("a denied or expired link gives the phone nothing", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const link = await s.call("POST", `/v1/children/${childId}/links`, {}, token);
  const claim = await s.call("POST", "/v1/link/claim", { code: link.body.code, deviceName: "Unknown", platform: "android" });
  await s.call("POST", `/v1/links/${link.body.id}/deny`, {}, token);
  assert.equal((await s.call("GET", `/v1/link/claim/${claim.body.claimId}`, undefined, claim.body.claimToken)).body.status, "denied");
  assert.equal((await s.call("POST", `/v1/links/${link.body.id}/approve`, {}, token)).status, 409);
  // A code can't be used twice, or after 10 minutes.
  assert.equal((await s.call("POST", "/v1/link/claim", { code: link.body.code, platform: "ios" })).status, 404);
  const late = await s.call("POST", `/v1/children/${childId}/links`, {}, token);
  s.clock.now += 11 * MIN;
  assert.equal((await s.call("POST", "/v1/link/claim", { code: late.body.code, platform: "ios" })).status, 404);
  assert.equal((await s.call("GET", `/v1/links/${late.body.id}`, undefined, token)).body.link.status, "expired");
});

test("guessing link codes is slowed down", async () => {
  const s = server();
  for (let i = 0; i < 10; i++) {
    s.clock.now += 15_000;
    assert.equal((await s.call("POST", "/v1/link/claim", { code: "00000" + i, captcha: i >= 3 ? HUMAN : undefined })).status, 404);
  }
  assert.equal((await s.call("POST", "/v1/link/claim", { code: "123456", captcha: HUMAN })).status, 429);
  assert.equal((await s.call("POST", "/v1/link/claim", { code: "123456" }, undefined, "10.0.0.2")).status, 404);
});

test("rules: checked, versioned, and sent to the phone only when changed", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken } = await linkedPhone(s, token, childId);
  const first = await s.call("POST", "/v1/device/checkin", { policyVersion: 0 }, deviceToken);
  const v = first.body.policyVersion;
  assert.equal((await s.call("POST", "/v1/device/checkin", { policyVersion: v }, deviceToken)).body.policy, undefined);
  const set = await s.call("PUT", `/v1/children/${childId}/policy`, {
    policy: {
      screenTime: { enabled: true, dailyMinutes: [180, 120, 120, 120, 120, 120, 180], downtime: { enabled: true, start: "21:30", end: "25:00", days: [0, 1, 9] } },
      apps: { limits: { "com.example.game": 30, "bad name!": 5 }, blocked: ["com.example.chat", 7] },
      web: { blocked: ["https://Example.com/page", "not a host!"] },
      sneaky: true,
    },
  }, token);
  assert.equal(set.status, 200);
  const p = set.body.policy;
  assert.deepEqual(p.screenTime.dailyMinutes, [180, 120, 120, 120, 120, 120, 180]);
  assert.equal(p.screenTime.downtime.start, "21:30");
  assert.equal(p.screenTime.downtime.end, "07:00"); // 25:00 isn't a time
  assert.deepEqual(p.screenTime.downtime.days, [0, 1]);
  assert.deepEqual(p.apps.limits, { "com.example.game": 30 });
  assert.deepEqual(p.apps.blocked, ["com.example.chat"]);
  assert.deepEqual(p.web.blocked, ["example.com"]);
  assert.equal(p.sneaky, undefined);
  assert.equal(p.keyboard.alerts, true); // untouched parts stay
  const next = await s.call("POST", "/v1/device/checkin", { policyVersion: v }, deviceToken);
  assert.equal(next.body.policyVersion, v + 1);
  assert.equal(next.body.policy.apps.limits["com.example.game"], 30);
});

test("the family's pulse changes when something new happens, and only then", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const v = async () => (await s.call("GET", "/v1/family/pulse", undefined, token)).body.v as string;
  const before = await v();
  assert.match(before, /^[\d.]+$/);
  assert.equal(await v(), before); // nothing new: the same
  const { deviceToken } = await linkedPhone(s, token, childId);
  const linked = await v();
  assert.notEqual(linked, before); // a phone joined
  await s.call("POST", "/v1/device/alerts", { level: "alert", message: "you are awful", score: 0.93, clientId: "p1" }, deviceToken);
  const alerted = await v();
  assert.notEqual(alerted, linked); // an alert came in
  assert.equal((await s.call("GET", "/v1/family/pulse")).status, 401); // parents only
});

test("alerts follow the parent's choices", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken } = await linkedPhone(s, token, childId);
  const sent = await s.call("POST", "/v1/device/alerts", { level: "alert", message: "you are awful", score: 0.93, clientId: "m1", appName: "Messages" }, deviceToken);
  assert.equal(sent.status, 201);
  assert.equal((await s.call("POST", "/v1/device/alerts", { level: "alert", message: "you are awful", clientId: "m1" }, deviceToken)).body.duplicate, true);
  const list = await s.call("GET", "/v1/alerts", undefined, token);
  assert.equal(list.body.alerts.length, 1);
  assert.equal(list.body.alerts[0].childName, "Alex");
  assert.equal(list.body.alerts[0].deviceName, "Alex's iPhone");
  await s.call("PUT", `/v1/children/${childId}/policy`, { keyboard: { shareText: false, wellbeing: false } }, token);
  await s.call("POST", "/v1/device/alerts", { level: "alert", message: "private words", clientId: "m2" }, deviceToken);
  assert.equal((await s.call("POST", "/v1/device/alerts", { level: "wellbeing", message: "sad", clientId: "m3" }, deviceToken)).body.ignored, true);
  const after = await s.call("GET", "/v1/alerts", undefined, token);
  assert.equal(after.body.alerts.length, 2);
  assert.equal(after.body.alerts[0].message, "(The message itself isn't shared.)");
  assert.equal((await s.call("DELETE", `/v1/alerts/${after.body.alerts[0].id}`, undefined, token)).status, 200);
  assert.equal((await s.call("POST", "/v1/device/alerts", { level: "nope", message: "x" }, deviceToken)).status, 400);
});

test("alerts say what they're about, and can be opened, saved and rated", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken } = await linkedPhone(s, token, childId);
  const post = (body: Record<string, unknown>) => s.call("POST", "/v1/device/alerts", body, deviceToken);
  await post({ level: "alert", message: "you are awful", clientId: "c1", appName: "Discord", appPackage: "com.discord", recipient: "Jordan" });
  await post({ level: "wellbeing", message: "i want to die", clientId: "c2" });
  await post({ level: "wellbeing", message: "pro ana tips", reason: "pro ana", kind: "search", clientId: "c3" });
  await post({ level: "alert", message: "corn hub", kind: "search", clientId: "c4" });
  await post({ level: "alert", message: "wanna buy some weed", category: "drugs", clientId: "c5" });
  await post({ level: "alert", message: "x", category: "made-up", clientId: "c6" });
  const list = (await s.call("GET", "/v1/alerts", undefined, token)).body.alerts;
  const by = (id: string) => list.find((a: any) => a.message === id);
  assert.equal(by("you are awful").category, "bullying");
  assert.equal(by("you are awful").recipient, "Jordan");
  assert.equal(by("i want to die").category, "mental_health");
  assert.equal(by("pro ana tips").category, "eating");
  assert.equal(by("corn hub").category, "sexual");
  assert.equal(by("wanna buy some weed").category, "drugs");
  assert.equal(by("x").category, "bullying"); // a category the server doesn't know is worked out instead
  assert.equal(by("you are awful").seen, false);
  assert.equal(by("you are awful").saved, false);
  assert.equal(by("you are awful").helpful, null);

  const id = by("you are awful").id;
  const opened = await s.call("PATCH", `/v1/alerts/${id}`, { seen: true, saved: true, helpful: true }, token);
  assert.equal(opened.status, 200);
  assert.deepEqual([opened.body.alert.seen, opened.body.alert.saved, opened.body.alert.helpful], [true, true, true]);
  assert.equal((await s.call("PATCH", `/v1/alerts/${id}`, { saved: false, helpful: null }, token)).body.alert.saved, false);
  assert.equal((await s.call("PATCH", "/v1/alerts/99999", { seen: true }, token)).status, 404);
  await s.call("POST", "/v1/alerts/read", {}, token);
  assert.ok((await s.call("GET", "/v1/alerts", undefined, token)).body.alerts.every((a: any) => a.seen));

  // Another family can't open, save or rate this family's alerts.
  const other = await parentWithChild(s, "other@example.com");
  assert.equal((await s.call("PATCH", `/v1/alerts/${id}`, { saved: true }, other.token)).status, 404);
});

test("apps keep their place through an update, and their icons are the family's own", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken } = await linkedPhone(s, token, childId);
  const png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==";
  const first = await s.call("POST", "/v1/device/apps", { apps: [{ package: "com.discord", name: "Discord" }, { package: "com.example.game", name: "Game" }] }, deviceToken);
  assert.deepEqual(first.body.needIcons.sort(), ["com.discord", "com.example.game"]);
  await s.call("PUT", `/v1/children/${childId}/policy`, { apps: { approveNew: true } }, token);
  // Discord is updating: Android doesn't list it for a moment, then it's back.
  await s.call("POST", "/v1/device/apps", { apps: [{ package: "com.example.game", name: "Game" }] }, deviceToken);
  assert.deepEqual((await s.call("GET", `/v1/children/${childId}/apps`, undefined, token)).body.apps.map((a: any) => a.package), ["com.example.game"]);
  const back = await s.call("POST", "/v1/device/apps", { apps: [{ package: "com.discord", name: "Discord", icon: png }, { package: "com.example.game", name: "Game", icon: "not a picture" }] }, deviceToken);
  assert.deepEqual(back.body.needIcons, ["com.example.game"]);
  assert.deepEqual((await s.call("POST", "/v1/device/checkin", {}, deviceToken)).body.pendingApps, []); // not new: no OK needed
  assert.equal((await s.call("GET", "/v1/requests", undefined, token)).body.requests.filter((r: any) => r.kind === "app").length, 0);
  assert.equal((await s.call("GET", `/v1/children/${childId}/apps`, undefined, token)).body.apps.length, 2);

  const icon = await s.call("GET", "/v1/icons/com.discord", undefined, token);
  assert.equal(icon.status, 200);
  assert.equal(icon.body[1], 0x50); // "P" of PNG
  assert.equal((await s.call("GET", "/v1/icons/com.example.game", undefined, token)).status, 404);
  await s.call("POST", "/v1/device/alerts", { level: "alert", message: "mean", appPackage: "com.discord", appName: "Discord", clientId: "a1" }, deviceToken);
  assert.equal((await s.call("GET", "/v1/alerts", undefined, token)).body.alerts[0].appIcon, true);
  const other = await parentWithChild(s, "other@example.com");
  assert.equal((await s.call("GET", "/v1/icons/com.discord", undefined, other.token)).status, 404);
});

test("asking for more time, a new app and a website", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken } = await linkedPhone(s, token, childId);
  await s.call("POST", "/v1/device/checkin", { timezone: "America/New_York" }, deviceToken);
  const ask = await s.call("POST", "/v1/device/requests", { kind: "time", detail: { minutes: 30 }, note: "finishing homework" }, deviceToken);
  assert.equal(ask.status, 201);
  assert.equal((await s.call("POST", "/v1/device/requests", { kind: "time", detail: { minutes: 30 } }, deviceToken)).body.duplicate, true);
  const pending = await s.call("GET", "/v1/requests", undefined, token);
  assert.equal(pending.body.requests[0].note, "finishing homework");
  await s.call("POST", `/v1/requests/${ask.body.id}`, { decision: "approve", minutes: 20 }, token);
  const check = await s.call("POST", "/v1/device/checkin", {}, deviceToken);
  assert.equal(check.body.today.bonusMinutes, 20);
  assert.equal(check.body.today.day, "2026-12-06");
  // The extra time also runs from when it's given (so it works through downtime and routines): 20 minutes from now.
  const from = check.body.today.bonusUntil - 20 * 60_000;
  await s.call("POST", `/v1/children/${childId}/bonus`, { minutes: 15 }, token);
  const more = (await s.call("POST", "/v1/device/checkin", {}, deviceToken)).body.today;
  assert.equal(more.bonusMinutes, 35);
  assert.equal(more.bonusUntil, from + 35 * 60_000);
  // Taking extra time back: never more than was given.
  assert.equal((await s.call("POST", `/v1/children/${childId}/bonus`, { minutes: -20 }, token)).body.bonusMinutes, 15);
  const less = (await s.call("POST", "/v1/device/checkin", {}, deviceToken)).body.today;
  assert.equal(less.bonusMinutes, 15);
  assert.equal(less.bonusUntil, from + 15 * 60_000);
  assert.equal((await s.call("POST", `/v1/children/${childId}/bonus`, { minutes: -60 }, token)).body.bonusMinutes, 0);
  assert.equal((await s.call("POST", `/v1/children/${childId}/bonus`, { minutes: -5 }, token)).status, 400);

  // New apps wait for approval once the parent turns that on (apps there at linking don't).
  await s.call("POST", "/v1/device/apps", { apps: [{ package: "com.apple.mobilesafari", name: "Safari" }] }, deviceToken);
  await s.call("PUT", `/v1/children/${childId}/policy`, { apps: { approveNew: true } }, token);
  await s.call("POST", "/v1/device/apps", { apps: [{ package: "com.apple.mobilesafari", name: "Safari" }, { package: "com.example.game", name: "Game" }, { package: "com.example.chat", name: "Chat" }] }, deviceToken);
  const waiting = await s.call("POST", "/v1/device/checkin", {}, deviceToken);
  assert.deepEqual(waiting.body.pendingApps.sort(), ["com.example.chat", "com.example.game"]);
  const reqs = (await s.call("GET", "/v1/requests", undefined, token)).body.requests.filter((r: any) => r.kind === "app");
  const game = reqs.find((r: any) => r.detail.package === "com.example.game");
  const chat = reqs.find((r: any) => r.detail.package === "com.example.chat");
  await s.call("POST", `/v1/requests/${game.id}`, { decision: "approve" }, token);
  await s.call("POST", `/v1/requests/${chat.id}`, { decision: "deny" }, token);
  const settled = await s.call("POST", "/v1/device/checkin", {}, deviceToken);
  assert.deepEqual(settled.body.pendingApps, []);
  assert.deepEqual(settled.body.policy.apps.blocked, ["com.example.chat"]);
  const apps = await s.call("GET", `/v1/children/${childId}/apps`, undefined, token);
  assert.equal(apps.body.apps.find((a: any) => a.package === "com.example.chat").blocked, true);

  const site = await s.call("POST", "/v1/device/requests", { kind: "site", detail: { host: "Wikipedia.org" } }, deviceToken);
  await s.call("POST", `/v1/requests/${site.body.id}`, { decision: "approve" }, token);
  assert.deepEqual((await s.call("GET", `/v1/children/${childId}/policy`, undefined, token)).body.policy.web.allowed, ["wikipedia.org"]);

  // With requests turned off, the phone can't ask.
  const off = await s.call("PUT", `/v1/children/${childId}/policy`, { phone: { requests: false } }, token);
  assert.deepEqual(off.body.policy.phone, { sos: true, requests: false, uninstallProtection: true });
  assert.equal((await s.call("POST", "/v1/device/requests", { kind: "time", detail: { minutes: 15 } }, deviceToken)).status, 403);
});

test("screen time, location and protections", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken } = await linkedPhone(s, token, childId);
  await s.call("POST", "/v1/device/checkin", { timezone: "Europe/London", status: { battery: 0.8, protections: { keyboard: true, fullAccess: true } } }, deviceToken);
  await s.call("POST", "/v1/device/usage", { day: "2026-12-06", apps: [{ package: "com.example.game", name: "Game", minutes: 45, opens: 6 }, { package: "com.apple.mobilesafari", name: "Safari", minutes: 20 }] }, deviceToken);
  await s.call("POST", "/v1/device/usage", { day: "2026-12-06", apps: [{ package: "com.example.game", name: "Game", minutes: 50 }] }, deviceToken);
  const fam = await s.call("GET", "/v1/family", undefined, token);
  assert.equal(fam.body.children[0].todayMinutes, 70);
  const week = await s.call("GET", `/v1/children/${childId}/usage?days=7`, undefined, token);
  assert.equal(week.body.days.length, 7);
  assert.equal(week.body.days[6].apps[0].name, "Game");
  assert.equal(week.body.days[6].apps[0].minutes, 50);

  // Location sharing is on from the start; with it off, nothing is kept.
  await s.call("PUT", `/v1/children/${childId}/policy`, { location: { enabled: false } }, token);
  assert.equal((await s.call("POST", "/v1/device/location", { lat: 51.5, lon: -0.12, accuracy: 20 }, deviceToken)).body.ignored, true);
  await s.call("PUT", `/v1/children/${childId}/policy`, { location: { enabled: true } }, token);
  await s.call("POST", "/v1/device/location", { lat: 51.5, lon: -0.12, accuracy: 20 }, deviceToken);
  const child = await s.call("GET", `/v1/children/${childId}`, undefined, token);
  assert.equal(child.body.location.lat, 51.5);
  assert.equal(child.body.location.deviceName, "Alex's iPhone");

  // Turning ReThink's keyboard off tells the parent.
  await s.call("POST", "/v1/device/checkin", { status: { protections: { keyboard: false, fullAccess: true } } }, deviceToken);
  const alerts = (await s.call("GET", "/v1/alerts", undefined, token)).body.alerts;
  assert.equal(alerts[0].level, "info");
  assert.equal(alerts[0].message, "ReThink Keyboard was turned off on Alex's iPhone.");

  // An iPhone whose keyboard hasn't come up for a day (another keyboard picked from the globe key).
  const used = Date.now() - 2 * 86400_000;
  await s.call("POST", "/v1/device/checkin", { status: { keyboardUsedAt: used, protections: { keyboard: true, keyboardInUse: true } } }, deviceToken);
  await s.call("POST", "/v1/device/checkin", { status: { keyboardUsedAt: used, protections: { keyboard: true, keyboardInUse: false } } }, deviceToken);
  const idle = (await s.call("GET", "/v1/alerts", undefined, token)).body.alerts;
  assert.equal(idle[0].message, "ReThink Keyboard hasn't been used on Alex's iPhone for a day. Another keyboard may be in use.");
  const phone = (await s.call("GET", `/v1/children/${childId}`, undefined, token)).body.child.devices[0];
  assert.equal(phone.status.keyboardUsedAt, used);

  // The keyboard noticing words typed with another keyboard: shown to the parent as a notice.
  await s.call("POST", "/v1/device/alerts", { clientId: "k1", level: "info", reason: "other_keyboard", message: "Typed with another keyboard instead of ReThink Keyboard." }, deviceToken);
  const typed = (await s.call("GET", "/v1/alerts", undefined, token)).body.alerts;
  assert.equal(typed[0].message, "Typed with another keyboard instead of ReThink Keyboard.");
  assert.equal(typed[0].reason, "other_keyboard");
});

test("today is from midnight where the child is: alerts, and apps used for under a minute", async () => {
  const s = server(); // noon on 6 December, UTC
  const { token, childId } = await parentWithChild(s);
  const { deviceToken } = await linkedPhone(s, token, childId);
  await s.call("POST", "/v1/device/checkin", { timezone: "Europe/London" }, deviceToken);
  const yesterday = Date.UTC(2026, 11, 5, 23), now = s.clock.now;
  await s.call("POST", "/v1/device/alerts", { level: "alert", message: "late last night", clientId: "y1", occurredAt: yesterday }, deviceToken);
  await s.call("POST", "/v1/device/alerts", { level: "alert", message: "this morning", clientId: "t1", occurredAt: now - 60_000 }, deviceToken);
  assert.equal((await s.call("GET", "/v1/family", undefined, token)).body.children[0].alertsToday, 1);
  // An app used for under a minute comes in at 0, putting right its earlier figure, and isn't listed.
  await s.call("POST", "/v1/device/usage", { day: "2026-12-06", apps: [{ package: "a.game", name: "Game", minutes: 5 }, { package: "a.chat", name: "Chat", minutes: 1 }] }, deviceToken);
  await s.call("POST", "/v1/device/usage", { day: "2026-12-06", apps: [{ package: "a.game", name: "Game", minutes: 6 }, { package: "a.chat", name: "Chat", minutes: 0 }] }, deviceToken);
  const day = (await s.call("GET", `/v1/children/${childId}/usage?days=1`, undefined, token)).body.days[0];
  assert.equal(day.minutes, 6);
  assert.deepEqual(day.apps.map((a: { name: string }) => a.name), ["Game"]);
});

test("locking a phone, ringing it, and unlinking", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken, deviceId } = await linkedPhone(s, token, childId);
  await s.call("POST", `/v1/devices/${deviceId}/lock`, { locked: true }, token);
  await s.call("POST", `/v1/devices/${deviceId}/commands`, { kind: "ring" }, token);
  const check = await s.call("POST", "/v1/device/checkin", {}, deviceToken);
  assert.equal(check.body.locked, true);
  assert.equal(check.body.commands[0].kind, "ring");
  await s.call("POST", `/v1/device/commands/${check.body.commands[0].id}/done`, {}, deviceToken);
  assert.deepEqual((await s.call("POST", "/v1/device/checkin", {}, deviceToken)).body.commands, []);
  // A child can't unlink without a code from their parent; wrong codes are refused, and the parent is told.
  assert.equal((await s.call("DELETE", "/v1/device", undefined, deviceToken)).status, 403);
  const { code } = (await s.call("POST", `/v1/children/${childId}/unlink-code`, {}, token)).body;
  assert.match(code, /^\d{6}$/);
  const wrong = code === "000000" ? "111111" : "000000";
  assert.equal((await s.call("POST", "/v1/device/unlink", { code: wrong }, deviceToken)).status, 403);
  assert.equal((await s.call("POST", "/v1/device/checkin", {}, deviceToken)).status, 200);
  assert.equal((await s.call("POST", "/v1/device/unlink", { code }, deviceToken)).status, 200);
  assert.equal((await s.call("POST", "/v1/device/checkin", {}, deviceToken)).status, 401);
  assert.equal((await s.call("GET", "/v1/alerts", undefined, token)).body.alerts[0].message, "Alex's iPhone was unlinked with your unlink code.");
});

test("guessing unlink codes is stopped after five tries", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken } = await linkedPhone(s, token, childId);
  const { code } = (await s.call("POST", `/v1/children/${childId}/unlink-code`, {}, token)).body;
  const wrong = code === "000000" ? "111111" : "000000";
  for (let i = 0; i < 2; i++) {
    s.clock.now += 15_000;
    assert.equal((await s.call("POST", "/v1/device/unlink", { code: wrong }, deviceToken)).status, 403);
  }
  s.clock.now += 15_000;
  assert.equal((await s.call("POST", "/v1/device/unlink", { code: wrong }, deviceToken)).status, 428);
  for (let i = 2; i < 5; i++) {
    s.clock.now += 15_000;
    assert.equal((await s.call("POST", "/v1/device/unlink", { code: wrong, captcha: HUMAN }, deviceToken)).status, 403);
  }
  // Even the right code waits now.
  assert.equal((await s.call("POST", "/v1/device/unlink", { code, captcha: HUMAN }, deviceToken)).status, 429);
});

test("a phone that stops checking in is noticed", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  await linkedPhone(s, token, childId);
  s.clock.now += 13 * 60 * 60_000; // an iPhone may be quiet for longer: nothing yet
  assert.equal((await s.call("GET", "/v1/feed", undefined, token)).body.alerts.length, 0);
  s.clock.now += 3 * 24 * 60 * 60_000;
  const a = (await s.call("GET", "/v1/feed", undefined, token)).body.alerts;
  assert.equal(a.length, 1);
  assert.match(a[0].message, /hasn't checked in for 3 days/);
  assert.equal((await s.call("GET", "/v1/feed", undefined, token)).body.alerts.length, 1); // told once
});

test("a computer can check a child's iPhone, and is noticed when it stops", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const link = await s.call("POST", `/v1/children/${childId}/links`, {}, token);
  const claim = await s.call("POST", "/v1/link/claim", { code: link.body.code, deviceName: "Sam's PC", platform: "computer", model: "Windows" });
  assert.equal(claim.status, 201);
  await s.call("POST", `/v1/links/${link.body.id}/approve`, {}, token);
  const { deviceToken } = (await s.call("GET", `/v1/link/claim/${claim.body.claimId}`, undefined, claim.body.claimToken)).body;
  assert.ok(deviceToken);
  const kid = (await s.call("GET", `/v1/children/${childId}`, undefined, token)).body.child;
  assert.equal(kid.devices[0].platform, "computer");
  // What it finds in the iPhone's messages: who with, and in which app.
  await s.call("POST", "/v1/device/alerts", { kind: "sent", level: "alert", message: "nobody likes you", recipient: "Jordan", appName: "Messages", clientId: "imsg-1" }, deviceToken);
  const a = (await s.call("GET", "/v1/alerts", undefined, token)).body.alerts;
  assert.deepEqual([a[0].recipient, a[0].appName, a[0].platform], ["Jordan", "Messages", "computer"]);
  // Three quiet days is fine for a computer; four isn't.
  s.clock.now += 3 * 24 * 60 * 60_000 + 60_000;
  assert.equal((await s.call("GET", "/v1/feed", undefined, token)).body.alerts.filter((x: any) => x.reason === "quiet").length, 0);
  s.clock.now += 24 * 60 * 60_000;
  const quiet = (await s.call("GET", "/v1/feed", undefined, token)).body.alerts.filter((x: any) => x.reason === "quiet");
  assert.equal(quiet.length, 1);
  assert.match(quiet[0].message, /hasn't checked the iPhone for 4 days/);
});

test("families can't see each other", async () => {
  const s = server();
  const one = await parentWithChild(s, "one@example.com");
  const two = await parentWithChild(s, "two@example.com");
  const { deviceId } = await linkedPhone(s, one.token, one.childId);
  assert.equal((await s.call("GET", `/v1/children/${one.childId}`, undefined, two.token)).status, 404);
  assert.equal((await s.call("PUT", `/v1/children/${one.childId}/policy`, { location: { enabled: true } }, two.token)).status, 404);
  assert.equal((await s.call("POST", `/v1/children/${one.childId}/links`, {}, two.token)).status, 404);
  assert.equal((await s.call("DELETE", `/v1/devices/${deviceId}`, undefined, two.token)).status, 404);
  assert.equal((await s.call("GET", "/v1/alerts", undefined, two.token)).body.alerts.length, 0);
});

test("a second parent joins with an invite code", async () => {
  const s = server();
  const one = await parentWithChild(s, "one@example.com");
  const two = await signUp(s, { email: "two@example.com", password: "password two", name: "Jo" });
  const inv = await s.call("POST", "/v1/family/invites", {}, one.token);
  assert.match(inv.body.code, /^[A-Z0-9]{4}-[A-Z0-9]{4}$/);
  assert.equal((await s.call("POST", "/v1/family/join", { code: inv.body.code }, two.body.token)).status, 200);
  const fam = await s.call("GET", "/v1/family", undefined, two.body.token);
  assert.equal(fam.body.children[0].name, "Alex");
  assert.deepEqual(fam.body.parents.map((p: any) => p.role), ["organiser", "parent"]);
  // An invite code works once.
  assert.equal((await s.call("POST", "/v1/family/join", { code: inv.body.code }, two.body.token)).status, 404);
});

test("deleting an account deletes the family's data", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken } = await linkedPhone(s, token, childId);
  await s.call("POST", "/v1/device/alerts", { level: "alert", message: "x" }, deviceToken);
  assert.equal((await s.call("DELETE", "/v1/me", { password: "wrong" }, token)).status, 403);
  assert.equal((await s.call("DELETE", "/v1/me", { password: "correct horse" }, token)).status, 200);
  for (const t of ["parents", "families", "children", "devices", "alerts", "sessions"]) {
    assert.equal((await s.db.first(`SELECT COUNT(*) AS n FROM ${t}`))!.n, 0, t);
  }
  assert.equal((await s.call("POST", "/v1/device/checkin", {}, deviceToken)).status, 401);
});

test("old data is deleted", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken } = await linkedPhone(s, token, childId);
  await s.call("POST", "/v1/device/alerts", { level: "alert", message: "old" }, deviceToken);
  await purge(s.db, s.clock.now + 31 * DAY);
  assert.equal((await s.db.first("SELECT COUNT(*) AS n FROM alerts"))!.n, 0);
});

test("unknown paths and bad bodies", async () => {
  const s = server();
  assert.equal((await s.call("GET", "/v1/nothing")).status, 404);
  assert.equal((await s.call("GET", "/v1/auth/signup")).status, 405);
  assert.equal((await s.call("GET", "/healthz")).body.ok, true);
  const r = await handle(new Request("https://rethink.test/v1/auth/signin", { method: "POST", body: "{nope" }), { db: s.db });
  assert.equal(r!.status, 400);
  assert.equal(await handle(new Request("https://rethink.test/index.html"), { db: s.db }), null);
});

test("an IPv6 network counts as one address for rate limits", async () => {
  assert.equal(ipKey("2001:db8:1:2:aaaa::1"), "2001:db8:1:2::/64");
  assert.equal(ipKey("2001:0db8:0001:0002:ffff:ffff:ffff:ffff"), "2001:db8:1:2::/64");
  assert.equal(ipKey("2001:db8::5"), "2001:db8:0:0::/64");
  assert.equal(ipKey("::ffff:192.0.2.7"), "192.0.2.7");
  assert.equal(ipKey("192.0.2.7"), "192.0.2.7");
  // Guessing link codes from a new address in the same network each time is still slowed down.
  const s = server();
  for (let i = 0; i < 10; i++) {
    s.clock.now += 15_000;
    const body = { code: "00000" + i, captcha: i >= 3 ? HUMAN : undefined };
    assert.equal((await s.call("POST", "/v1/link/claim", body, undefined, `2001:db8:1:2::${i + 1}`)).status, 404);
  }
  assert.equal((await s.call("POST", "/v1/link/claim", { code: "123456", captcha: HUMAN }, undefined, "2001:db8:1:2::99")).status, 429);
  assert.equal((await s.call("POST", "/v1/link/claim", { code: "123456" }, undefined, "2001:db8:1:3::1")).status, 404);
});

test("a phone can't flood the family with alerts", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken } = await linkedPhone(s, token, childId);
  for (let i = 0; i < 120; i++) {
    assert.equal((await s.call("POST", "/v1/device/alerts", { level: "alert", message: "hi " + i, clientId: "c" + i }, deviceToken)).status, 201);
  }
  assert.equal((await s.call("POST", "/v1/device/alerts", { level: "alert", message: "one more", clientId: "x" }, deviceToken)).status, 429);
  s.clock.now += 61 * MIN; // an hour later it can send again
  assert.equal((await s.call("POST", "/v1/device/alerts", { level: "alert", message: "later", clientId: "y" }, deviceToken)).status, 201);
});

test("signing in to an email with no account says the same as a wrong password", async () => {
  const s = server();
  await parentWithChild(s);
  const none = await s.call("POST", "/v1/auth/signin", { email: "nobody@example.com", password: "correct horse" });
  const wrong = await s.call("POST", "/v1/auth/signin", { email: "parent@example.com", password: "wrong horse" });
  assert.equal(none.status, 401);
  assert.deepEqual(none.body, wrong.body);
});

test("a message is never to or from the child themselves: it's one they wrote", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken } = await linkedPhone(s, token, childId, "qr");
  const name = (await s.call("GET", `/v1/children/${childId}`, undefined, token)).body.child.name;
  // Their own reply, read from a notification as if they'd got it, with their name on it; and a sent one "to" them.
  await s.call("POST", "/v1/device/alerts", { kind: "incoming", level: "alert", message: "you're so ugly", recipient: name, appName: "WhatsApp", clientId: "o1" }, deviceToken);
  await s.call("POST", "/v1/device/alerts", { kind: "sent", level: "alert", message: "nobody likes you", recipient: `${name} Smith`, clientId: "o2" }, deviceToken);
  await s.call("POST", "/v1/device/alerts", { kind: "sent", level: "alert", message: "loser", recipient: "You", clientId: "o3" }, deviceToken);
  // Someone else stays named.
  await s.call("POST", "/v1/device/alerts", { kind: "sent", level: "alert", message: "go away", recipient: "Jordan", clientId: "o4" }, deviceToken);
  const list = (await s.call("GET", "/v1/alerts", undefined, token)).body.alerts;
  assert.deepEqual(list.map((a: any) => [a.message, a.kind, a.recipient]).sort(),
    [["go away", "sent", "Jordan"], ["loser", "sent", null], ["nobody likes you", "sent", null], ["you're so ugly", "sent", null]]);
});

test("incoming messages and searches follow their own switches", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken } = await linkedPhone(s, token, childId, "qr");
  // Incoming messages are checked from the start; with that turned off, nothing is kept.
  assert.equal((await s.call("GET", `/v1/children/${childId}/policy`, undefined, token)).body.policy.keyboard.incoming, true);
  await s.call("PUT", `/v1/children/${childId}/policy`, { keyboard: { incoming: false, photos: false } }, token);
  const off = await s.call("POST", "/v1/device/alerts", { kind: "incoming", level: "alert", message: "nobody likes you", recipient: "Jordan", clientId: "i1" }, deviceToken);
  assert.equal(off.body.ignored, true);
  await s.call("PUT", `/v1/children/${childId}/policy`, { keyboard: { incoming: true, shareText: false } }, token);
  await s.call("POST", "/v1/device/alerts", { kind: "incoming", level: "alert", message: "nobody likes you", recipient: "Jordan", appName: "WhatsApp", clientId: "i2" }, deviceToken);
  // A search shows what was searched, even with "Include the Message" off.
  await s.call("POST", "/v1/device/alerts", { kind: "search", level: "wellbeing", message: "how to kill myself", appName: "YouTube", clientId: "s1" }, deviceToken);
  const list = (await s.call("GET", "/v1/alerts", undefined, token)).body.alerts;
  assert.deepEqual(list.map((a: any) => [a.kind, a.message]), [["search", "how to kill myself"], ["incoming", "(The message itself isn't shared.)"]]);
  assert.equal(list[1].recipient, "Jordan");
  await s.call("PUT", `/v1/children/${childId}/policy`, { web: { searchAlerts: false } }, token);
  assert.equal((await s.call("POST", "/v1/device/alerts", { kind: "search", level: "alert", message: "x", clientId: "s2" }, deviceToken)).body.ignored, true);
  assert.equal((await s.call("POST", "/v1/device/alerts", { kind: "sos", level: "alert", message: "x" }, deviceToken)).status, 400);
  // Photo checks turned off keep nothing, and only "may show nudity" is ever kept.
  assert.equal((await s.call("POST", "/v1/device/alerts", { kind: "photo", level: "alert", message: "x", clientId: "p1" }, deviceToken)).body.ignored, true);
  await s.call("PUT", `/v1/children/${childId}/policy`, { keyboard: { photos: true, shareText: true } }, token);
  assert.equal((await s.call("GET", `/v1/children/${childId}/policy`, undefined, token)).body.policy.keyboard.photos, true);
  await s.call("POST", "/v1/device/alerts", { kind: "photo", level: "alert", message: "IMG_0042.jpg", appName: "Photos", clientId: "p2" }, deviceToken);
  const photo = (await s.call("GET", "/v1/alerts", undefined, token)).body.alerts.find((a: any) => a.kind === "photo");
  assert.equal(photo.message, "A picture that may show nudity");
});

test("SOS tells every parent at once, with where the phone is", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken } = await linkedPhone(s, token, childId, "qr");
  const sos = await s.call("POST", "/v1/device/sos", { lat: 53.35, lon: -6.26, accuracy: 12 }, deviceToken);
  assert.equal(sos.status, 201);
  const feed = (await s.call("GET", "/v1/feed?after=0", undefined, token)).body.alerts;
  assert.equal(feed[0].level, "sos");
  assert.equal(feed[0].kind, "sos");
  assert.equal(feed[0].message, "Alex pressed SOS on Alex's Pixel.");
  assert.deepEqual([feed[0].lat, feed[0].lon], [53.35, -6.26]);
  // Without a location it still goes.
  assert.equal((await s.call("POST", "/v1/device/sos", {}, deviceToken)).status, 201);
});

test("arriving at and leaving places", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken } = await linkedPhone(s, token, childId, "qr");
  const school = { id: "school", name: "School", lat: 53.3500, lon: -6.2600, radius: 200 };
  const rules = await s.call("PUT", `/v1/children/${childId}/policy`, { location: { enabled: true, places: [school, { name: "", lat: 1, lon: 1 }, { name: "Far", lat: 200, lon: 0 }] } }, token);
  assert.deepEqual(rules.body.policy.location.places, [school]);
  const at = (lat: number, lon: number, accuracy = 20) => { s.clock.now += 5 * MIN; return s.call("POST", "/v1/device/location", { lat, lon, accuracy }, deviceToken); };
  await at(53.3600, -6.2600);       // 1.1 km away
  await at(53.3505, -6.2601);       // inside
  await at(53.3506, -6.2602);       // still inside: nothing new
  await at(53.3700, -6.2600, 900);  // a vague fix doesn't count
  await at(53.3600, -6.2600);       // left
  const places = (await s.call("GET", "/v1/alerts", undefined, token)).body.alerts.filter((a: any) => a.kind === "place");
  assert.deepEqual(places.map((a: any) => a.message), ["Alex left School.", "Alex arrived at School."]);
  assert.equal(places[0].level, "info");
});

test("category limits are checked", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const r = await s.call("PUT", `/v1/children/${childId}/policy`, { apps: { categoryLimits: { game: 30, social: 5000, toys: 10, video: "x" } } }, token);
  assert.deepEqual(r.body.policy.apps.categoryLimits, { game: 30, social: 1440 });
});

test("a parent can download the family's data, without secrets", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken } = await linkedPhone(s, token, childId, "qr");
  await s.call("POST", "/v1/device/alerts", { level: "alert", message: "you are awful", clientId: "m1" }, deviceToken);
  await s.call("PUT", `/v1/children/${childId}/policy`, { location: { enabled: true } }, token);
  await s.call("POST", "/v1/device/location", { lat: 51.5, lon: -0.12, accuracy: 20 }, deviceToken);
  const r = await s.call("GET", "/v1/me/export", undefined, token);
  assert.equal(r.status, 200);
  assert.equal(r.body.you.email, "parent@example.com");
  assert.equal(r.body.children[0].name, "Alex");
  assert.equal(r.body.phones[0].name, "Alex's Pixel");
  assert.equal(r.body.alerts[0].message, "you are awful");
  assert.equal(r.body.locations[0].lat, 51.5);
  const raw = JSON.stringify(r.body);
  for (const secret of ["pbkdf2", "token_hash", "recovery", deviceToken, token]) assert.ok(!raw.includes(secret), secret);
  // Another family's parent gets their own data only.
  const other = await parentWithChild(s, "other@example.com");
  const theirs = await s.call("GET", "/v1/me/export", undefined, other.token);
  assert.equal(theirs.body.alerts.length, 0);
  assert.equal(theirs.body.phones.length, 0);
});

// A tiny real JPEG (1×1 grey), as the apps send after making the picture small.
const JPEG = "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/wAALCAABAAEBAREA/8QAFAABAAAAAAAAAAAAAAAAAAAACf/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AKp//2Q==";

async function photoBytes(s: ReturnType<typeof server>, id: string, token: string) {
  const r = await handle(new Request(`https://rethink.test/v1/photos/${id}`, { headers: { Authorization: "Bearer " + token } }), { db: s.db, now: s.clock.now, ip: "10.0.0.1" });
  return r!;
}

test("a parent's own picture, name and email", async () => {
  const s = server();
  const { token } = await parentWithChild(s);
  const set = await s.call("PUT", "/v1/me/photo", { photo: JPEG }, token);
  assert.equal(set.status, 200);
  const id = set.body.photo as string;
  assert.equal((await s.call("GET", "/v1/me", undefined, token)).body.me.photo, id);
  assert.equal((await s.call("GET", "/v1/family", undefined, token)).body.me.photo, id);
  const got = await photoBytes(s, id, token);
  assert.equal(got.status, 200);
  assert.equal(got.headers.get("Content-Type"), "image/jpeg");
  assert.equal((await got.arrayBuffer()).byteLength, Buffer.from(JPEG, "base64").length);
  // Not a JPEG, or too big: refused.
  assert.equal((await s.call("PUT", "/v1/me/photo", { photo: Buffer.from("<svg></svg>").toString("base64") }, token)).status, 400);
  assert.equal((await s.call("PUT", "/v1/me/photo", { photo: "/9j/" + "A".repeat(70_000) }, token)).status, 413);
  // A new picture replaces the old, which is gone.
  const again = await s.call("PUT", "/v1/me/photo", { photo: JPEG }, token);
  assert.equal((await photoBytes(s, id, token)).status, 404);
  assert.equal((await s.call("DELETE", "/v1/me/photo", undefined, token)).body.photo, null);
  assert.equal((await photoBytes(s, again.body.photo, token)).status, 404);
  // A new name; a new email only with the password, and not one another account has.
  assert.equal((await s.call("PATCH", "/v1/me", { name: "Sam Rivera" }, token)).body.me.name, "Sam Rivera");
  assert.equal((await s.call("PATCH", "/v1/me", { email: "new@example.com" }, token)).status, 403);
  assert.equal((await s.call("PATCH", "/v1/me", { email: "new@example.com", password: "wrong one" }, token)).status, 403);
  // A wrong password doesn't sign the parent out (the apps sign out on 401).
  assert.equal((await s.call("POST", "/v1/me/password", { current: "wrong one", password: "a new password" }, token)).status, 403);
  assert.equal((await s.call("GET", "/v1/me", undefined, token)).status, 200);
  // Android sends PATCH as POST, saying so.
  const viaPost = await handle(new Request("https://rethink.test/v1/me", { method: "POST", headers: { Authorization: "Bearer " + token, "Content-Type": "application/json", "X-HTTP-Method-Override": "PATCH" }, body: JSON.stringify({ name: "Sam R" }) }), { db: s.db, now: s.clock.now, ip: "10.0.0.1" });
  assert.equal((await viaPost!.json()).me.name, "Sam R");
  await signUp(s, { email: "taken@example.com", password: "correct horse", name: "Other" });
  // Three wrong passwords so far: the robot check comes next.
  assert.equal((await s.call("PATCH", "/v1/me", { email: "taken@example.com", password: "correct horse" }, token)).status, 428);
  assert.equal((await s.call("PATCH", "/v1/me", { email: "taken@example.com", password: "correct horse", captcha: HUMAN }, token)).status, 409);
  s.clock.now += MIN; // five password tries were in this minute: slower now
  const moved = await s.call("PATCH", "/v1/me", { email: "New@Example.com", password: "correct horse" }, token);
  assert.equal(moved.body.me.email, "new@example.com");
  assert.equal((await s.call("POST", "/v1/auth/signin", { email: "new@example.com", password: "correct horse" })).status, 200);
  // The family's name, made from the organiser's first name, follows it; one chosen by the family stays.
  const familyName = async () => (await s.call("GET", "/v1/family", undefined, token)).body.family.name;
  assert.equal(await familyName(), "Sam's Family");
  await s.call("PATCH", "/v1/me", { name: "Jo Rivera" }, token);
  assert.equal(await familyName(), "Jo's Family");
  // Left behind by an earlier name (before it followed): it catches up the next time they save their name.
  await s.call("PATCH", "/v1/family", { name: "Old's Family" }, token);
  await s.call("PATCH", "/v1/me", { name: "Jo Rivera" }, token);
  assert.equal(await familyName(), "Jo's Family");
  // Another parent's name doesn't change it.
  const other = await signUp(s, { email: "other.parent@example.com", password: "password two", name: "Pat" });
  const inv = await s.call("POST", "/v1/family/invites", {}, token);
  assert.equal((await s.call("POST", "/v1/family/join", { code: inv.body.code }, other.body.token)).status, 200);
  await s.call("PATCH", "/v1/me", { name: "Pat Lee" }, other.body.token);
  assert.equal(await familyName(), "Jo's Family");
  await s.call("PATCH", "/v1/family", { name: "The Riveras" }, token);
  await s.call("PATCH", "/v1/me", { name: "Kim Rivera" }, token);
  assert.equal(await familyName(), "The Riveras");
});

test("a child's picture: set by a parent, seen only in the family", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken } = await linkedPhone(s, token, childId);
  const set = await s.call("PUT", `/v1/children/${childId}/photo`, { photo: JPEG }, token);
  const id = set.body.photo as string;
  assert.equal((await s.call("GET", `/v1/children/${childId}`, undefined, token)).body.child.photo, id);
  assert.equal((await s.call("POST", "/v1/device/checkin", { status: {} }, deviceToken)).body.child.photo, id);
  assert.equal((await photoBytes(s, id, deviceToken)).status, 200); // the child's own phone
  const other = await parentWithChild(s, "other@example.com");
  assert.equal((await photoBytes(s, id, other.token)).status, 404); // another family
  assert.equal((await s.call("PUT", `/v1/children/${childId}/photo`, { photo: JPEG }, other.token)).status, 404);
  await s.call("DELETE", `/v1/children/${childId}`, undefined, token);
  assert.equal((await s.db.first("SELECT COUNT(*) AS n FROM photos"))!.n, 0);
});

test("a child asks to change their name and picture; a parent decides", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken } = await linkedPhone(s, token, childId);
  assert.equal((await s.call("POST", "/v1/device/profile", {}, deviceToken)).status, 400);
  const ask = await s.call("POST", "/v1/device/profile", { name: "Lexi", photo: JPEG }, deviceToken);
  assert.equal(ask.status, 201);
  let waiting = (await s.call("GET", "/v1/requests", undefined, token)).body.requests;
  assert.equal(waiting.length, 1);
  assert.equal(waiting[0].kind, "profile");
  assert.equal(waiting[0].detail.name, "Lexi");
  const asked = waiting[0].detail.photo as string;
  assert.equal((await photoBytes(s, asked, token)).status, 200); // the parent sees the picture before deciding
  assert.equal((await s.call("GET", "/v1/family", undefined, token)).body.children[0].name, "Alex"); // nothing changes yet
  // Asking again replaces the first request, and its picture.
  await s.call("POST", "/v1/device/profile", { name: "Lex", photo: JPEG }, deviceToken);
  waiting = (await s.call("GET", "/v1/requests", undefined, token)).body.requests;
  assert.equal(waiting.length, 1);
  assert.equal((await photoBytes(s, asked, token)).status, 404);
  // Not allowed: nothing changes and the picture is gone.
  await s.call("POST", `/v1/requests/${waiting[0].id}`, { decision: "deny" }, token);
  assert.equal((await photoBytes(s, waiting[0].detail.photo, token)).status, 404);
  assert.equal((await s.call("GET", "/v1/family", undefined, token)).body.children[0].photo, null);
  // Allowed: the new name and picture.
  await s.call("POST", "/v1/device/profile", { name: "Lexi", photo: JPEG }, deviceToken);
  const r = (await s.call("GET", "/v1/requests", undefined, token)).body.requests[0];
  await s.call("POST", `/v1/requests/${r.id}`, { decision: "approve" }, token);
  const kid = (await s.call("GET", "/v1/family", undefined, token)).body.children[0];
  assert.equal(kid.name, "Lexi");
  assert.equal(kid.photo, r.detail.photo);
  // With requests turned off, the child can't ask.
  const policy = (await s.call("GET", `/v1/children/${childId}/policy`, undefined, token)).body.policy;
  await s.call("PUT", `/v1/children/${childId}/policy`, { policy: { ...policy, phone: { ...policy.phone, requests: false } } }, token);
  assert.equal((await s.call("POST", "/v1/device/profile", { name: "Al" }, deviceToken)).status, 403);
});

test("a child's whole date of birth", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  // An older app's year alone still works.
  assert.equal((await s.call("GET", `/v1/children/${childId}`, undefined, token)).body.child.birthYear, 2014);
  assert.equal((await s.call("GET", `/v1/children/${childId}`, undefined, token)).body.child.birthDate, null);
  const made = await s.call("POST", "/v1/children", { name: "Maya", birthDate: "2017-03-09" }, token);
  assert.equal(made.status, 201);
  assert.equal(made.body.child.birthDate, "2017-03-09");
  assert.equal(made.body.child.birthYear, 2017);
  // Not a real day, in the future, or too long ago: refused.
  for (const bad of ["2017-02-30", "2017-3-9", "09/03/2017", "2027-01-01", "1990-01-01", 20170309]) {
    assert.equal((await s.call("POST", "/v1/children", { name: "X", birthDate: bad }, token)).status, 400, String(bad));
  }
  // Changed, then taken away.
  assert.equal((await s.call("PATCH", `/v1/children/${childId}`, { birthDate: "2014-11-30" }, token)).status, 200);
  let c = (await s.call("GET", `/v1/children/${childId}`, undefined, token)).body.child;
  assert.deepEqual([c.birthDate, c.birthYear], ["2014-11-30", 2014]);
  assert.equal((await s.call("PATCH", `/v1/children/${childId}`, { name: "Alex" }, token)).status, 200);
  c = (await s.call("GET", `/v1/children/${childId}`, undefined, token)).body.child;
  assert.equal(c.birthDate, "2014-11-30", "a change to something else keeps it");
  const exported = await s.call("GET", "/v1/me/export", undefined, token);
  assert.equal(exported.body.children.find((x: any) => x.id === childId).birthDate, "2014-11-30");
  assert.equal((await s.call("PATCH", `/v1/children/${childId}`, { birthDate: null }, token)).status, 200);
  c = (await s.call("GET", `/v1/children/${childId}`, undefined, token)).body.child;
  assert.deepEqual([c.birthDate, c.birthYear], [null, null]);
});

test("a phone with a push address is woken when its parent changes something", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken, deviceId } = await linkedPhone(s, token, childId, "qr");
  // No address yet: nothing is sent.
  await s.call("POST", `/v1/devices/${deviceId}/lock`, { locked: true }, token);
  await s.settle();
  assert.equal(s.pushed.length, 0);
  assert.equal((await s.call("POST", "/v1/device/checkin", { pushToken: "fcm-abc" }, deviceToken)).status, 200);
  const woke = async (why: string, act: () => Promise<unknown>) => {
    s.pushed.length = 0;
    await act();
    await s.settle();
    assert.deepEqual(s.pushed, [{ token: "fcm-abc", data: { kind: "sync", why } }], why);
  };
  await woke("lock", () => s.call("POST", `/v1/devices/${deviceId}/lock`, { locked: false }, token));
  await woke("ring", () => s.call("POST", `/v1/devices/${deviceId}/commands`, { kind: "ring" }, token));
  await woke("rules", () => s.call("PUT", `/v1/children/${childId}/policy`, { policy: { apps: { blocked: ["com.game"] } } }, token));
  await woke("time", () => s.call("POST", `/v1/children/${childId}/bonus`, { minutes: 15 }, token));
  // The push says nothing about the family: only "check in".
  assert.ok(!JSON.stringify(s.pushed).includes("Alex"));
  // An address that no longer works is forgotten.
  s.gone.add("fcm-abc");
  await woke("lock", () => s.call("POST", `/v1/devices/${deviceId}/lock`, { locked: true }, token));
  s.pushed.length = 0;
  await s.call("POST", `/v1/devices/${deviceId}/lock`, { locked: false }, token);
  await s.settle();
  assert.equal(s.pushed.length, 0);
  // Unlinking wakes it, so it hears at once that it's no longer linked.
  await s.call("POST", "/v1/device/checkin", { pushToken: "fcm-new" }, deviceToken);
  s.pushed.length = 0;
  await s.call("DELETE", `/v1/devices/${deviceId}`, undefined, token);
  await s.settle();
  assert.deepEqual(s.pushed.map((x) => x.data.why), ["unlinked"]);
  assert.equal((await s.call("POST", "/v1/device/checkin", {}, deviceToken)).status, 401);
});

test("an SOS or a worrying alert tells every parent's phone in the family to check now", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken } = await linkedPhone(s, token, childId, "qr");
  // A second parent in the family, and a parent in another family, each with a phone.
  const two = await signUp(s, { email: "second@example.com", password: "correct horse", name: "Jo Parent" });
  const inv = await s.call("POST", "/v1/family/invites", {}, token);
  assert.equal((await s.call("POST", "/v1/family/join", { code: inv.body.code }, two.body.token)).status, 200);
  const other = await parentWithChild(s, "other@example.com");
  const told = async (act: () => Promise<unknown>) => {
    s.pushed.length = 0;
    await act();
    await s.settle();
    return s.pushed.map((p) => p.token).sort();
  };
  // No push addresses yet: nothing is sent.
  assert.deepEqual(await told(() => s.call("POST", "/v1/device/sos", {}, deviceToken)), []);
  for (const [t, address] of [[token, "fcm-parent-1"], [two.body.token, "fcm-parent-2"], [other.token, "fcm-other"]]) {
    assert.equal((await s.call("PUT", "/v1/me/push", { token: address }, t)).status, 200);
  }
  // The child's own phone has one too, but it isn't told about its own alerts.
  await s.call("POST", "/v1/device/checkin", { pushToken: "fcm-child" }, deviceToken);
  // SOS: both parents' phones, not the other family's, and the push says only "check alerts now".
  assert.deepEqual(await told(() => s.call("POST", "/v1/device/sos", { lat: 51.5, lon: -0.12 }, deviceToken)), ["fcm-parent-1", "fcm-parent-2"]);
  assert.deepEqual(s.pushed.map((p) => p.data), [{ kind: "alerts" }, { kind: "alerts" }]);
  assert.ok(!/Alex|Sam|Jo|sos|51\.5/i.test(JSON.stringify(s.pushed)));
  // An alert that shows in Alerts Today: the same.
  const hurtful = () => s.call("POST", "/v1/device/alerts", { level: "alert", message: "you are awful", clientId: "p1" }, deviceToken);
  assert.deepEqual(await told(hurtful), ["fcm-parent-1", "fcm-parent-2"]);
  assert.deepEqual(await told(() => s.call("POST", "/v1/device/alerts", { level: "wellbeing", message: "sad", clientId: "p2" }, deviceToken)), ["fcm-parent-1", "fcm-parent-2"]);
  // Sent again by a phone that didn't hear back: not told twice.
  assert.deepEqual(await told(hurtful), []);
  // "info" ones (not in Alerts Today) and ones the parent turned off wait for the usual check.
  assert.deepEqual(await told(() => s.call("POST", "/v1/device/alerts", { level: "info", reason: "other_keyboard", message: "Typed with another keyboard.", clientId: "p3" }, deviceToken)), []);
  await s.call("PUT", `/v1/children/${childId}/policy`, { keyboard: { wellbeing: false } }, token);
  assert.deepEqual(await told(() => s.call("POST", "/v1/device/alerts", { level: "wellbeing", message: "sad", clientId: "p4" }, deviceToken)), []);
  // The phone checks and finds them.
  const feed = await s.call("GET", "/v1/feed?after=0", undefined, two.body.token);
  assert.deepEqual(feed.body.alerts.filter((a: any) => a.level !== "info").map((a: any) => a.level), ["wellbeing", "alert", "sos", "sos"]);
});

test("a parent's push address is kept with the sign-in, and forgotten on sign-out or when it stops working", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken } = await linkedPhone(s, token, childId, "qr");
  const sos = async () => {
    s.pushed.length = 0;
    assert.equal((await s.call("POST", "/v1/device/sos", {}, deviceToken)).status, 201);
    await s.settle();
    return s.pushed.map((p) => p.token);
  };
  // Signed in again on the same phone (after signing out with no signal): only the newest sign-in gets them, so nothing comes twice.
  await s.call("PUT", "/v1/me/push", { token: "fcm-phone" }, token);
  const again = (await s.call("POST", "/v1/auth/signin", { email: "parent@example.com", password: "correct horse" })).body.token as string;
  await s.call("PUT", "/v1/me/push", { token: "fcm-phone" }, again);
  assert.deepEqual(await sos(), ["fcm-phone"]);
  // Notifications turned off: an empty address, or DELETE, takes it away.
  await s.call("PUT", "/v1/me/push", { token: "" }, again);
  assert.deepEqual(await sos(), []);
  await s.call("PUT", "/v1/me/push", { token: "fcm-phone" }, again);
  assert.equal((await s.call("DELETE", "/v1/me/push", undefined, again)).status, 200);
  assert.deepEqual(await sos(), []);
  // Signing out forgets it.
  await s.call("PUT", "/v1/me/push", { token: "fcm-phone" }, again);
  await s.call("POST", "/v1/auth/signout", {}, again);
  assert.deepEqual(await sos(), []);
  // An address Firebase says no longer works (the app was uninstalled) is forgotten.
  await s.call("PUT", "/v1/me/push", { token: "fcm-old" }, token);
  s.gone.add("fcm-old");
  assert.deepEqual(await sos(), ["fcm-old"]);
  assert.deepEqual(await sos(), []);
  // Only a signed-in parent gives one, and it has to be an address.
  assert.equal((await s.call("PUT", "/v1/me/push", { token: "fcm-x" }, deviceToken)).status, 401);
  assert.equal((await s.call("PUT", "/v1/me/push", { token: 42 }, token)).status, 400);
  assert.equal((await s.call("PUT", "/v1/me/push", { token: "x".repeat(5000) }, token)).status, 400);
  // It isn't in the family's data export.
  await s.call("PUT", "/v1/me/push", { token: "fcm-kept" }, token);
  assert.ok(!JSON.stringify((await s.call("GET", "/v1/me/export", undefined, token)).body).includes("fcm-kept"));
});

test("the live map: looking makes phones send where they are, and stops a minute after", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken } = await linkedPhone(s, token, childId, "qr");
  await s.call("POST", "/v1/device/checkin", { pushToken: "fcm-live" }, deviceToken);
  // Location sharing off: nothing to show, and the phone isn't asked.
  await s.call("PUT", `/v1/children/${childId}/policy`, { location: { enabled: false } }, token);
  await s.settle();
  s.pushed.length = 0;
  let map = await s.call("POST", "/v1/family/live", {}, token);
  assert.equal(map.status, 200);
  assert.equal(map.body.children[0].sharing, false);
  await s.settle();
  assert.equal(s.pushed.length, 0);
  assert.equal((await s.call("POST", "/v1/device/checkin", {}, deviceToken)).body.live, false);

  await s.call("PUT", `/v1/children/${childId}/policy`, { policy: { location: { enabled: true } } }, token);
  await s.settle();
  s.pushed.length = 0;
  map = await s.call("POST", "/v1/family/live", { childId }, token);
  assert.equal(map.body.children[0].sharing, true);
  assert.equal(map.body.children[0].devices[0].location, null);
  await s.settle();
  assert.deepEqual(s.pushed.map((x) => x.data.why), ["live"]);
  assert.equal((await s.call("POST", "/v1/device/checkin", {}, deviceToken)).body.live, true);
  const sentAt = s.clock.now;
  const sent = await s.call("POST", "/v1/device/location", { lat: 51.5, lon: -0.12, accuracy: 12, at: sentAt }, deviceToken);
  assert.equal(sent.body.live, true);
  // Looking again while it's sending doesn't wake it again.
  s.clock.now += 10_000;
  map = await s.call("POST", "/v1/family/live", {}, token);
  await s.settle();
  assert.deepEqual(s.pushed.map((x) => x.data.why), ["live"]);
  // Gone quiet (asleep) for over 30 seconds: woken again, but not on every look.
  s.clock.now += 25_000;
  await s.call("POST", "/v1/family/live", {}, token);
  await s.call("POST", "/v1/family/live", {}, token);
  await s.settle();
  assert.deepEqual(s.pushed.map((x) => x.data.why), ["live", "live"]);
  assert.deepEqual(map.body.children[0].devices[0].location, { lat: 51.5, lon: -0.12, accuracy: 12, at: sentAt });
  // A minute after the last look, the phone is told to stop.
  s.clock.now += 61_000;
  assert.equal((await s.call("POST", "/v1/device/location", { lat: 51.5, lon: -0.12, at: s.clock.now }, deviceToken)).body.live, false);
  assert.equal((await s.call("POST", "/v1/device/checkin", {}, deviceToken)).body.live, false);
  // Every 15 seconds for an hour is allowed.
  for (let i = 0; i < 240; i++) {
    s.clock.now += 1;
    assert.equal((await s.call("POST", "/v1/device/location", { lat: 51.5, lon: -0.12, at: s.clock.now }, deviceToken)).status, 200);
  }
  // Another family's child can't be watched.
  const other = await parentWithChild(s, "other@example.com");
  assert.equal((await s.call("POST", "/v1/family/live", { childId: other.childId }, token)).status, 404);
});

test("alert emails, a cap on them, and Sunday's weekly email", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken } = await linkedPhone(s, token, childId, "qr");
  // On from the start; turned off, nothing is sent.
  assert.equal((await s.call("GET", "/v1/me", undefined, token)).body.me.emailAlerts, true);
  assert.equal((await s.call("GET", "/v1/me", undefined, token)).body.me.weeklyEmail, true);
  await s.call("PATCH", "/v1/me", { emailAlerts: false }, token);
  const hurtful = (n: number, extra: Record<string, unknown> = {}) => s.call("POST", "/v1/device/alerts",
    { level: "alert", message: "you are so stupid", appName: "Messages", recipient: "555-1234", clientId: `m${n}`, ...extra }, deviceToken);
  await hurtful(0);
  await s.settle();
  assert.equal(s.sent.length, 0); // turned off
  const on = await s.call("PATCH", "/v1/me", { emailAlerts: true, weeklyEmail: true }, token);
  assert.equal(on.status, 200);
  assert.equal(on.body.me.emailAlerts, true);
  assert.equal(on.body.me.weeklyEmail, true);
  await hurtful(1, { category: "drugs" });
  await s.settle();
  assert.equal(s.sent.length, 1);
  assert.equal(s.sent[0].subject, "Drugs & Alcohol alert for Alex");
  assert.match(s.sent[0].text, /Alex sent a message that may be about drugs & alcohol to 555-1234 in Messages\./);
  // Every alert email can be unsubscribed from, from the email or the mail app's own button, without signing in.
  const off = s.sent[0].text.match(/Unsubscribe: (\S+)/)![1];
  assert.equal(s.sent[0].headers?.["List-Unsubscribe"], `<${off}>`);
  assert.equal(s.sent[0].headers?.["List-Unsubscribe-Post"], "List-Unsubscribe=One-Click");
  assert.match(s.sent[0].html ?? "", />Unsubscribe</);
  const path = off.replace(/^https:\/\/[^/]+/, "");
  const look = await s.raw("GET", path);
  assert.equal(look.status, 200);
  assert.match(await look.text(), /Stop Alert Emails\?/);
  assert.equal((await s.call("GET", "/v1/me", undefined, token)).body.me.emailAlerts, true); // looking changes nothing
  assert.equal((await s.raw("POST", path.replace(/k=[^&]+/, "k=" + "x".repeat(32)), "List-Unsubscribe=One-Click")).status, 404);
  const done = await s.raw("POST", path, "List-Unsubscribe=One-Click");
  assert.equal(done.status, 200);
  assert.match(await done.text(), /You're Unsubscribed/);
  assert.equal((await s.call("GET", "/v1/me", undefined, token)).body.me.emailAlerts, false);
  await s.call("PATCH", "/v1/me", { emailAlerts: true }, token);
  assert.doesNotMatch(s.sent[0].text, /stupid/); // the message itself stays in ReThink
  // Notices aren't emailed; a bad day stops at MAIL_PER_DAY; an SOS always goes.
  await s.call("POST", "/v1/device/alerts", { level: "info", message: "ReThink was updated" }, deviceToken);
  for (let i = 2; i < MAIL_PER_DAY + 6; i++) await hurtful(i);
  await s.settle();
  assert.equal(s.sent.length, MAIL_PER_DAY);
  await s.call("POST", "/v1/device/sos", {}, deviceToken);
  await s.settle();
  assert.equal(s.sent.at(-1)!.subject, "SOS from Alex");
  // The next day, they come again.
  s.clock.now += 86_400_000;
  await hurtful(99);
  await s.settle();
  assert.equal(s.sent.at(-1)!.subject, "Bullying alert for Alex");

  // Sunday's email: this week's screen time against last week's, the apps used most, the alerts.
  s.clock.now = Date.UTC(2026, 11, 13, 4); // a Sunday
  await s.call("POST", "/v1/device/usage", { day: "2026-12-10", apps: [{ package: "com.google.android.youtube", name: "YouTube", minutes: 90 }] }, deviceToken);
  await s.call("POST", "/v1/device/usage", { day: "2026-12-03", apps: [{ package: "com.google.android.youtube", name: "YouTube", minutes: 60 }] }, deviceToken);
  const weekly: { to: string; subject: string; text: string }[] = [];
  const mail = { send: async (to: string, subject: string, text: string) => { weekly.push({ to, subject, text }); return true } };
  assert.equal(await weeklyEmails(s.db, mail, s.clock.now), 1);
  assert.equal(weekly[0].subject, "Your family's week in ReThink");
  assert.match(weekly[0].text, /Alex\nScreen time: 1 hr 30 min this week, about 13 min a day, 50% more than the week before\./);
  assert.match(weekly[0].text, /Most used: YouTube \(1 hr 30 min\)\./);
  assert.equal(await weeklyEmails(s.db, mail, s.clock.now + 3_600_000), 0); // once a week
  assert.equal(await weeklyEmails(s.db, mail, s.clock.now + 86_400_000), 0); // Sundays only
});

test("websites, videos and searches, and the child's day in order", async () => {
  const s = server();
  const { token, childId } = await parentWithChild(s);
  const { deviceToken } = await linkedPhone(s, token, childId, "qr");
  await s.call("POST", "/v1/device/checkin", { timezone: "Europe/London" }, deviceToken);
  const at = s.clock.now - 3_600_000;
  const sent = await s.call("POST", "/v1/device/activity", { items: [
    { kind: "site", at, title: "bbc.co.uk", detail: "BBC News", appName: "Chrome", appPackage: "com.android.chrome", clientId: "a1" },
    { kind: "video", at: at + 60_000, title: "How volcanoes work", detail: "Science Channel", appName: "YouTube", clientId: "a2" },
    { kind: "search", at: at + 120_000, title: "volcano facts", appName: "Chrome", clientId: "a3" },
    { kind: "site", at, title: "bbc.co.uk", clientId: "a1" }, // sent twice: kept once
    { kind: "nonsense", title: "x" },
  ] }, deviceToken);
  assert.equal(sent.status, 201);
  assert.equal(sent.body.added, 3);
  const sites = await s.call("GET", `/v1/children/${childId}/activity?kind=site`, undefined, token);
  assert.deepEqual(sites.body.items.map((i: any) => [i.title, i.detail, i.appName]), [["bbc.co.uk", "BBC News", "Chrome"]]);
  assert.equal((await s.call("GET", `/v1/children/${childId}/activity`, undefined, token)).body.items.length, 3);

  // Where they were: points close together are one stay, named by the parent's place.
  await s.call("PUT", `/v1/children/${childId}/policy`, { location: { enabled: true, places: [{ name: "School", lat: 51.5, lon: -0.12, radius: 200 }] } }, token);
  s.clock.now -= 2 * 3_600_000;
  await s.call("POST", "/v1/device/location", { lat: 51.5, lon: -0.12, accuracy: 20 }, deviceToken);
  s.clock.now += 30 * 60_000;
  await s.call("POST", "/v1/device/location", { lat: 51.5003, lon: -0.1202, accuracy: 20 }, deviceToken);
  s.clock.now += 60 * 60_000;
  await s.call("POST", "/v1/device/location", { lat: 51.53, lon: -0.1, accuracy: 20 }, deviceToken);
  s.clock.now += 30 * 60_000;
  await s.call("POST", "/v1/device/alerts", { level: "alert", message: "you are so stupid", clientId: "x" }, deviceToken);
  const day = await s.call("GET", `/v1/children/${childId}/timeline`, undefined, token);
  assert.equal(day.status, 200);
  assert.equal(day.body.day, "2026-12-06");
  assert.deepEqual(day.body.items.map((i: any) => i.type), ["place", "site", "video", "search", "place", "alert"]);
  assert.equal(day.body.items[0].place, "School");
  assert.equal(day.body.items[0].until - day.body.items[0].at, 30 * 60_000);
  assert.equal(day.body.items[4].place, null);
  assert.equal((await s.call("GET", `/v1/children/${childId}/timeline?day=2026-12-05`, undefined, token)).body.items.length, 0);
  assert.equal((await s.call("GET", `/v1/children/${childId}/timeline?day=2025-01-01`, undefined, token)).status, 400);

  // A parent can turn history off: the phone's sends are then ignored.
  await s.call("PUT", `/v1/children/${childId}/policy`, { web: { history: false } }, token);
  assert.equal((await s.call("POST", "/v1/device/activity", { items: [{ kind: "site", title: "example.com" }] }, deviceToken)).body.ignored, true);
  // Routines are kept, checked.
  const saved = await s.call("PUT", `/v1/children/${childId}/policy`, { screenTime: { routines: [
    { name: "Homework", icon: "book", start: "16:00", end: "18:00", days: [1, 2, 3, 4], block: ["game", "social", "bogus"] },
    { name: "", start: "16:00" },
  ] } }, token);
  assert.deepEqual(saved.body.policy.screenTime.routines, [{ id: "routine1", name: "Homework", icon: "book", block: ["game", "social"], enabled: true, start: "16:00", end: "18:00", days: [1, 2, 3, 4] }]);
});

test("Sign in with Google: a new account with the terms agreed, the same account again, and an account by email", async () => {
  const s = server();
  assert.deepEqual((await s.call("GET", "/v1/auth/options")).body, { google: true });
  s.googleUsers["g-new"] = { sub: "111", email: "Gale@Example.com", emailVerified: true, name: "Gale" };
  s.googleUsers["g-unverified"] = { sub: "222", email: "someone@example.com", emailVerified: false, name: "Someone" };
  const challengeOf = (v: string) => createHash("sha256").update(v).digest("base64url");
  /** Starts a sign-in as an app would, and comes back from Google with the given made-up code. */
  async function viaGoogle(googleCode: string | null, o: { app?: string; terms?: boolean; port?: number; verifier?: string } = {}) {
    s.clock.now += MIN; // starting again and again within a minute waits a minute
    const verifier = o.verifier ?? "v".repeat(20) + Math.random().toString(36).slice(2);
    const state = "state" + Math.random().toString(36).slice(2) + "xxxxxxxxxxxxxxxx";
    const q = new URLSearchParams({ app: o.app ?? "web", state, challenge: challengeOf(verifier), ...(o.terms ? { terms: "1" } : {}), ...(o.port ? { port: String(o.port) } : {}) });
    const start = await s.call("GET", "/v1/auth/google/start?" + q);
    assert.equal(start.status, 302);
    const to = new URL(start.location!);
    assert.equal(to.origin + to.pathname, "https://accounts.google.com/o/oauth2/v2/auth");
    assert.equal(to.searchParams.get("client_id"), "test-client");
    assert.equal(to.searchParams.get("redirect_uri"), "https://rethink.test/v1/auth/google/callback");
    assert.equal(to.searchParams.get("scope"), "openid email profile");
    const back = await s.call("GET", "/v1/auth/google/callback?" + new URLSearchParams({ state: to.searchParams.get("state")!, ...(googleCode ? { code: googleCode } : { error: "access_denied" }) }));
    assert.equal(back.status, 302);
    const loc = back.location!;
    const answer = new URLSearchParams(loc.slice(loc.search(/[?&#]code=|[?&#]error=/) + 1).replace(/^google&/, ""));
    assert.equal(answer.get("state"), state); // the app's own check
    return { loc, verifier, code: answer.get("code"), error: answer.get("error") };
  }

  // Links that aren't right, or Google not set up, never start a sign-in.
  assert.equal((await s.call("GET", "/v1/auth/google/start?app=web&state=short&challenge=x")).status, 400);
  assert.equal((await s.call("GET", "/v1/auth/google/start?" + new URLSearchParams({ app: "desktop", state: "s".repeat(20), challenge: challengeOf("a") }))).status, 400); // no port

  // A new Google account, but the terms weren't agreed to (Sign In rather than Create Account): no account is made.
  const noTerms = await viaGoogle("g-new");
  assert.equal(noTerms.error, "terms");
  assert.ok(noTerms.loc.startsWith("https://rethink.test/dashboard#google&"));
  // Cancelled at Google, or an email Google hasn't checked: no sign-in.
  assert.equal((await viaGoogle(null, { terms: true })).error, "cancelled");
  assert.equal((await viaGoogle("g-unverified", { terms: true })).error, "google");
  assert.equal((await s.db.first("SELECT COUNT(*) AS n FROM parents")).n, 0);

  // With the terms agreed: an account, signed in once the app shows the secret it started with, and only once.
  const made = await viaGoogle("g-new", { terms: true });
  assert.ok(made.code);
  assert.equal((await s.call("POST", "/v1/auth/google/finish", { code: made.code, verifier: "not-the-one" })).status, 401);
  assert.equal((await s.call("POST", "/v1/auth/google/finish", { code: made.code, verifier: made.verifier })).status, 401); // used up by the wrong try
  s.clock.now += MIN;
  const again = await viaGoogle("g-new", { terms: true });
  const signedIn = await s.call("POST", "/v1/auth/google/finish", { code: again.code, verifier: again.verifier });
  assert.equal(signedIn.status, 200);
  assert.equal(signedIn.body.me.email, "gale@example.com");
  assert.equal(signedIn.body.me.name, "Gale");
  assert.equal(signedIn.body.me.role, "organiser");
  assert.equal((await s.call("GET", "/v1/family", undefined, signedIn.body.token)).body.family.name, "Gale's Family");
  assert.equal((await s.call("POST", "/v1/auth/google/finish", { code: again.code, verifier: again.verifier })).status, 401); // once only
  assert.equal((await s.db.first("SELECT COUNT(*) AS n FROM parents")).n, 1);
  const p = await s.db.first("SELECT terms_at, email_alerts FROM parents");
  assert.ok(p.terms_at && p.email_alerts);
  // No password yet: asking for it again says how to set one.
  const del = await s.call("DELETE", "/v1/me", { password: "anything at all" }, signedIn.body.token);
  assert.equal(del.status, 403);
  assert.match(del.body.error, /Forgot Password/);

  // The same Google account from Sign In later, from the phone and the computer apps: the same account.
  const phone = await viaGoogle("g-new", { app: "android" });
  assert.ok(phone.loc.startsWith("rethink://auth?code="));
  assert.equal((await s.call("POST", "/v1/auth/google/finish", { code: phone.code, verifier: phone.verifier })).body.me.id, signedIn.body.me.id);
  const computer = await viaGoogle("g-new", { app: "desktop", port: 51234 });
  assert.ok(computer.loc.startsWith("http://127.0.0.1:51234/google?code="));
  assert.equal((await s.call("POST", "/v1/auth/google/finish", { code: computer.code, verifier: computer.verifier })).body.me.id, signedIn.body.me.id);

  // An account made with a password: Google with the same (checked) email signs in to it.
  const pw = await signUp(s, { email: "sam@example.com", password: "correct horse", name: "Sam Parent" });
  s.googleUsers["g-sam"] = { sub: "333", email: "sam@example.com", emailVerified: true, name: "Samuel" };
  const sam = await viaGoogle("g-sam", { app: "ios" });
  const samIn = await s.call("POST", "/v1/auth/google/finish", { code: sam.code, verifier: sam.verifier });
  assert.equal(samIn.body.me.id, pw.body.me.id);
  assert.equal(samIn.body.me.name, "Sam Parent");
  assert.equal((await s.call("POST", "/v1/auth/signin", { email: "sam@example.com", password: "correct horse" })).status, 200); // the password still works

  // A sign-in left too long at Google runs out.
  const verifier = "w".repeat(30);
  const start = await s.call("GET", "/v1/auth/google/start?" + new URLSearchParams({ app: "web", state: "s".repeat(20), challenge: challengeOf(verifier) }));
  s.clock.now += 11 * MIN;
  assert.equal((await s.call("GET", "/v1/auth/google/callback?" + new URLSearchParams({ state: new URL(start.location!).searchParams.get("state")!, code: "g-new" }))).status, 400);
});
