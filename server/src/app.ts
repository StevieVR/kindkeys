// The ReThink server: parent accounts, families and children, linking phones, the rules each phone
// follows, and what the phones report back (alerts, requests, screen time, apps, location).
// The same code runs on Cloudflare Workers (worker.ts) and on Node for testing (node.ts).
import type { Db, Row } from "./db.ts";
import { hashPassword, hmac, randomDigits, randomId, randomToken, recoveryKey, sameText, sha256, verifyPassword } from "./crypto.ts";
import { defaultPolicy, mergePolicy, readPolicy, type Place } from "./policy.ts";
import type { Pusher } from "./push.ts";

export const VERSION = "2.0.0";
const MIN = 60_000, HOUR = 60 * MIN, DAY = 24 * HOUR;
export const KEEP = { alerts: 30 * DAY, locations: 7 * DAY, usage: 35 * DAY, sessions: 90 * DAY, requests: 30 * DAY, activity: 30 * DAY };
const LINK_TTL = 10 * MIN, APPROVE_TTL = 15 * MIN, INVITE_TTL = 7 * DAY, UNLINK_TTL = 10 * MIN;
/** How long a phone can go without checking in before the parent is told: iPhones check in less often. */
// A computer only checks the iPhone when both are on the same Wi-Fi, so it may go a few days without.
const QUIET = { android: 12 * HOUR, ios: 3 * DAY, computer: 4 * DAY };
const MAX_BODY = 64 * 1024;
export const COLORS = ["blue", "purple", "pink", "red", "orange", "yellow", "green", "teal", "indigo"];
const LEVELS = new Set(["alert", "wellbeing", "warn", "info"]);

export class HttpError extends Error {
  status: number;
  extra?: Record<string, unknown>;
  constructor(status: number, message: string, extra?: Record<string, unknown>) {
    super(message);
    this.status = status;
    this.extra = extra;
  }
}

/** The "not a robot" check (Cloudflare Turnstile): the key the apps and website show it with, and how an answer is checked. */
export type Captcha = { siteKey: string; verify(token: string): Promise<boolean> };

/** Cloudflare's test keys: the check shows but always passes. Used until real keys are set (TURNSTILE_SITE_KEY, TURNSTILE_SECRET). */
const TEST_SITE_KEY = "1x00000000000000000000AA", TEST_SECRET = "1x0000000000000000000000000000000AA";

/** Turnstile with these keys: Cloudflare says whether an answer is real, unused and recent. */
export function turnstile(siteKey?: string, secret?: string): Captcha {
  return {
    siteKey: siteKey || TEST_SITE_KEY,
    async verify(token: string): Promise<boolean> {
      const form = new FormData();
      form.append("secret", secret || TEST_SECRET);
      form.append("response", token);
      try {
        const r = await fetch("https://challenges.cloudflare.com/turnstile/v0/siteverify", { method: "POST", body: form });
        return ((await r.json()) as { success?: boolean }).success === true;
      } catch {
        return false;
      }
    },
  };
}

/** Sends ReThink's emails (the codes for a forgotten password). Says whether the email went. */
export type Mailer = { send(to: string, subject: string, text: string, html: string, headers?: Record<string, string>): Promise<boolean> };

/** Resend's email service, once its key (RESEND_API_KEY) and the address to send from (MAIL_FROM) are set. */
export function resend(apiKey?: string, from?: string): Mailer | undefined {
  if (!apiKey || !from) return undefined;
  return {
    async send(to, subject, text, html, headers) {
      try {
        const r = await fetch("https://api.resend.com/emails", {
          method: "POST",
          headers: { Authorization: "Bearer " + apiKey, "Content-Type": "application/json" },
          body: JSON.stringify({ from, to: [to], subject, text, html, ...(headers ? { headers } : {}) }),
        });
        // Alert and weekly emails go without anyone waiting on them: a refusal is noted in the server's log, with
        // Resend's kind of error only (its message can name an address).
        if (!r.ok) console.error(`Email not sent: Resend answered ${r.status} ${String((await r.json().catch(() => ({})) as any)?.name ?? "")}`.trim());
        return r.ok;
      } catch (e) {
        console.error("Email not sent: Resend couldn't be reached", e instanceof Error ? e.name : "");
        return false;
      }
    },
  };
}

/**
 * push: wakes children's Android phones when something changes for them, and parents' Android phones when there's
 * an SOS or a worrying alert (Firebase, once set up).
 * later: runs work after the answer is sent (Cloudflare's waitUntil), so a parent isn't kept waiting for it.
 */
export type Env = { db: Db; now?: number; ip?: string; captcha?: Captcha; mail?: Mailer; push?: Pusher; google?: Google; pepper?: string; later?: (p: Promise<unknown>) => void };
type Ctx = {
  db: Db; now: number; ip: string; origin: string; req: Request; p: string[]; q: URLSearchParams; body: any; captcha: Captcha; mail: Mailer | null;
  push: Pusher | null; google: Google | null; pepper: string | null; later: (p: Promise<unknown>) => void;
};

/** Sign in with Google: who a Google account is, from the code Google sends back after the parent picks one. */
export type Google = {
  clientId: string; exchange(code: string, redirectUri: string): Promise<GoogleUser | null>;
  authorize?: string; // where the parent picks their account: Google's own page, unless pretending on a test computer
};
export type GoogleUser = { sub: string; email: string; emailVerified: boolean; name: string };

/** Google's sign-in, once GOOGLE_CLIENT_ID and GOOGLE_CLIENT_SECRET are set (a Google Cloud "Web application" key). */
export function googleSignIn(clientId?: string, secret?: string): Google | undefined {
  // Pasted keys can carry a space or line break at either end.
  clientId = clientId?.trim();
  secret = secret?.trim();
  if (!clientId || !secret) return undefined;
  return {
    clientId,
    async exchange(code, redirectUri) {
      const r = await fetch("https://oauth2.googleapis.com/token", {
        method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({ code, client_id: clientId, client_secret: secret, redirect_uri: redirectUri, grant_type: "authorization_code" }),
      });
      if (!r.ok) return null;
      const idToken = String(((await r.json()) as any).id_token ?? "");
      // Straight from Google over HTTPS, so who sent it is known; what it says is still checked.
      const part = idToken.split(".")[1];
      if (!part) return null;
      const t = JSON.parse(atob(part.replace(/-/g, "+").replace(/_/g, "/")));
      if (t.aud !== clientId || !["accounts.google.com", "https://accounts.google.com"].includes(t.iss) || t.exp * 1000 < Date.now()) return null;
      return { sub: String(t.sub), email: String(t.email ?? ""), emailVerified: t.email_verified === true || t.email_verified === "true",
        name: String(t.given_name || t.name || "").slice(0, 60) };
    },
  };
}
type Parent = { id: string; email: string; name: string; familyId: string; role: string; photo: string | null; emailAlerts: boolean; weeklyEmail: boolean; passcodeVersion: number };
type Result = [number, unknown];
type Route = [string, RegExp, "none" | "parent" | "device" | "either", (c: Ctx, who: any) => Promise<Result>];

// ---- small helpers -------------------------------------------------------------------------------

const ok: Result = [200, { ok: true }];

function text(v: unknown, max: number): string {
  return typeof v === "string" ? v.trim().slice(0, max) : "";
}

function need(v: unknown, max: number, what: string): string {
  const s = text(v, max);
  if (!s) throw new HttpError(400, `${what} is required.`);
  return s;
}

function num(v: unknown): number | null {
  return typeof v === "number" && isFinite(v) ? v : null;
}

/**
 * A child's date of birth from the apps: "YYYY-MM-DD", a real day, not in the future and no more than 25 years
 * ago. undefined when it wasn't given at all, null to take it away.
 */
function birthDate(v: unknown, now: number): string | null | undefined {
  if (v === undefined) return undefined;
  if (v === null || v === "") return null;
  const m = typeof v === "string" ? /^(\d{4})-(\d{2})-(\d{2})$/.exec(v) : null;
  const d = m ? new Date(Date.UTC(+m[1], +m[2] - 1, +m[3])) : null;
  if (!m || !d || d.getUTCFullYear() !== +m[1] || d.getUTCMonth() !== +m[2] - 1 || d.getUTCDate() !== +m[3]) {
    throw new HttpError(400, "Enter a real date of birth.");
  }
  const today = new Date(now);
  if (d.getTime() > now + DAY || +m[1] < today.getUTCFullYear() - 25) throw new HttpError(400, "Enter your child's date of birth.");
  return v as string;
}

function bearer(req: Request): string {
  const a = req.headers.get("Authorization") ?? "";
  if (!a.startsWith("Bearer ") || a.length < 16) throw new HttpError(401, "Please sign in.");
  return a.slice(7).trim();
}

/** The child's day (YYYY-MM-DD) in their phone's time zone. */
export function localDay(tz: string | null | undefined, at: number): string {
  try {
    return new Intl.DateTimeFormat("en-CA", { timeZone: tz || "UTC", year: "numeric", month: "2-digit", day: "2-digit" })
      .format(new Date(at));
  } catch {
    return new Date(at).toISOString().slice(0, 10);
  }
}

/** When the child's day that [at] falls in began, in their phone's time zone. */
export function dayStart(tz: string | null | undefined, at: number): number {
  try {
    const parts = new Intl.DateTimeFormat("en-GB", { timeZone: tz || "UTC", hour: "2-digit", minute: "2-digit", second: "2-digit", hourCycle: "h23" })
      .formatToParts(new Date(at));
    const n = (type: string) => Number(parts.find((p) => p.type === type)?.value ?? 0);
    return at - ((n("hour") * 60 + n("minute")) * 60 + n("second")) * 1000 - (at % 1000);
  } catch {
    return at - (at % DAY);
  }
}

async function tooMany(c: Ctx, key: string, max: number, window: number): Promise<boolean> {
  const r = await c.db.first("SELECT COUNT(*) AS n FROM attempts WHERE key = ? AND at > ?", key, c.now - window);
  return (r?.n ?? 0) >= max;
}

async function failed(c: Ctx, ...keys: string[]): Promise<void> {
  for (const key of keys) await c.db.run("INSERT INTO attempts (key, at) VALUES (?, ?)", key, c.now);
}

/** How many wrong tries (counted with failed) in a window before the "not a robot" check, and before waiting. */
type Limit = { key: string; captchaAfter: number; max: number; window: number };

/**
 * Before a password or code is checked. Trying again and again within a minute waits a minute, right or wrong.
 * After a few wrong tries, each try after that needs the "not a robot" check; after many, only waiting helps.
 */
async function guard(c: Ctx, wait: string, ...limits: Limit[]): Promise<void> {
  const fast = "fast:" + limits[0].key, fastHere = "fast-ip:" + c.ip;
  if (await tooMany(c, fast, 5, MIN) || await tooMany(c, fastHere, 30, MIN)) {
    throw new HttpError(429, "That's too quick. Wait a minute and try again.");
  }
  for (const l of limits) if (await tooMany(c, l.key, l.max, l.window)) throw new HttpError(429, wait);
  for (const l of limits) {
    if (!(await tooMany(c, l.key, l.captchaAfter, l.window))) continue;
    // Sent back for the check: nothing was tried, so it doesn't count as trying.
    const token = text(c.body?.captcha, 4096);
    if (!token) throw new HttpError(428, "Show you're not a robot to keep going.", { captcha: c.captcha.siteKey });
    if (!(await c.captcha.verify(token))) throw new HttpError(428, "That check didn't work. Try it again.", { captcha: c.captcha.siteKey });
    break;
  }
  await failed(c, fast, fastHere);
}

/** A right password or code: the wrong ones before it no longer count against this account. */
async function forgive(c: Ctx, key: string): Promise<void> {
  await c.db.run("DELETE FROM attempts WHERE key = ?", key);
}

/**
 * Who is asking, for rate limits. An IPv6 network (/64) is what one home or phone gets, with billions of
 * addresses in it, so it counts as one: otherwise each guess could come from a new address.
 */
export function ipKey(ip: string): string {
  const a = ip.trim().replace(/^\[|\]$/g, "").replace(/%.*$/, "").toLowerCase();
  if (!a.includes(":")) return a;
  if (/^::ffff:\d+\.\d+\.\d+\.\d+$/.test(a)) return a.slice(7); // an IPv4 address written as IPv6
  const [head, tail] = a.split("::");
  const h = head ? head.split(":") : [], t = tail ? tail.split(":") : [];
  const groups = tail === undefined ? h : [...h, ...Array(Math.max(0, 8 - h.length - t.length)).fill("0"), ...t];
  return groups.slice(0, 4).map((g) => (parseInt(g, 16) || 0).toString(16)).join(":") + "::/64";
}

/** Limits what one phone can send in an hour, so a phone (or someone with its token) can't flood the family or the server. */
async function deviceLimit(c: Ctx, dev: Row, what: string, max: number): Promise<void> {
  const key = `${what}:${dev.id}`;
  if (await tooMany(c, key, max, HOUR)) throw new HttpError(429, "Too many updates from this phone. It will try again later.");
  await failed(c, key); // counts every upload, not only failures
}

function cleanEmail(v: unknown): string {
  const e = text(v, 200).toLowerCase();
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(e)) throw new HttpError(400, "Enter a valid email address.");
  return e;
}

/** Passwords on every list of the most used ones (8 characters or more), never allowed. */
const COMMON_PASSWORDS = new Set(("password password1 password12 password123 passw0rd p@ssw0rd p@ssword 12345678 123456789 1234567890 " +
  "0123456789 87654321 11111111 00000000 12341234 11223344 123123123 147258369 qwertyui qwertyuiop qwerty12 qwerty123 " +
  "1q2w3e4r 1qaz2wsx zaq12wsx qazwsxedc 123qweasd asdfghjk asdfasdf zxcvbnm1 iloveyou iloveyou1 sunshine princess " +
  "football football1 baseball welcome1 welcome123 abc12345 abcd1234 letmein1 superman starwars trustno1 whatever " +
  "dragon12 monkey12 admin123 administrator changeme liverpool chelsea1 arsenal1 manchester michael1 jennifer computer " +
  "internet samsung1 iphone12 secret12 mypassword rethink1 rethink123 kindkeys").split(" "));

/**
 * A new password: 8 to 200 characters, and not one that's easily guessed (one of the most used, one character over
 * and over, or the email address it's for).
 */
function checkPassword(v: unknown, email?: string): string {
  if (typeof v !== "string" || v.length < 8) throw new HttpError(400, "Use a password of at least 8 characters.");
  if (v.length > 200) throw new HttpError(400, "That password is too long.");
  const low = v.toLowerCase();
  if (COMMON_PASSWORDS.has(low) || /^(.)\1+$/.test(v) || (email && (low === email || low === email.split("@")[0]))) {
    throw new HttpError(400, "That password is too easy to guess. Try a longer one, like three random words.");
  }
  return v;
}

// ---- who is asking -------------------------------------------------------------------------------

async function newSession(c: Ctx, parentId: string): Promise<string> {
  const token = randomToken("s_");
  const label = text(c.body?.deviceName, 60) || null;
  await c.db.run("INSERT INTO sessions (token_hash, parent_id, label, created_at, last_used) VALUES (?, ?, ?, ?, ?)",
    await sha256(token), parentId, label, c.now, c.now);
  return token;
}

async function parentFor(c: Ctx): Promise<Parent> {
  const hash = await sha256(bearer(c.req));
  const r = await c.db.first(
    `SELECT p.id, p.email, p.name, p.photo, p.email_alerts, p.weekly_email, p.passcode_version, m.family_id, m.role, s.last_used FROM sessions s
     JOIN parents p ON p.id = s.parent_id JOIN members m ON m.parent_id = p.id WHERE s.token_hash = ?`, hash);
  if (!r || r.last_used < c.now - KEEP.sessions) throw new HttpError(401, "Please sign in again.");
  if (c.now - r.last_used > HOUR) await c.db.run("UPDATE sessions SET last_used = ? WHERE token_hash = ?", c.now, hash);
  return { id: r.id, email: r.email, name: r.name, familyId: r.family_id, role: r.role, photo: r.photo ?? null,
    emailAlerts: !!r.email_alerts, weeklyEmail: !!r.weekly_email, passcodeVersion: r.passcode_version ?? 0 };
}

async function deviceFor(c: Ctx): Promise<Row> {
  const r = await c.db.first("SELECT * FROM devices WHERE token_hash = ?", await sha256(bearer(c.req)));
  if (!r) throw new HttpError(401, "This phone is no longer linked.");
  await c.db.run("UPDATE devices SET last_seen = ? WHERE id = ?", c.now, r.id);
  return r;
}

// ---- profile pictures ------------------------------------------------------------------------------

const MAX_PHOTO = 48 * 1024; // bytes: the apps send 256 px JPEGs of 10 to 30 KB

/** A picture as sent: base64 JPEG (a data: URL is fine too), small enough and really a JPEG. */
function photoData(v: unknown): string {
  if (typeof v !== "string" || !v) throw new HttpError(400, "Choose a picture.");
  const b64 = v.replace(/^data:image\/jpeg;base64,/, "").replace(/\s/g, "");
  if (!/^[A-Za-z0-9+/]+={0,2}$/.test(b64)) throw new HttpError(400, "That picture couldn't be read.");
  if (b64.length * 0.75 > MAX_PHOTO + 3) throw new HttpError(413, "That picture is too big.");
  const head = atob(b64.slice(0, 8));
  if (head.charCodeAt(0) !== 0xff || head.charCodeAt(1) !== 0xd8 || head.charCodeAt(2) !== 0xff) throw new HttpError(400, "Pictures need to be JPEGs.");
  return b64;
}

async function savePhoto(c: Ctx, owner: string, v: unknown): Promise<string> {
  const data = photoData(v), id = randomId();
  await c.db.run("INSERT INTO photos (id, owner, data, created_at) VALUES (?, ?, ?, ?)", id, owner, data, c.now);
  return id;
}

async function dropPhoto(c: Ctx, id: unknown): Promise<void> {
  if (typeof id === "string" && id) await c.db.run("DELETE FROM photos WHERE id = ?", id);
}

/** A picture, to a parent or child's phone in the family it belongs to. Its id changes with every new picture, so it can be kept. */
async function getPhoto(c: Ctx, who: any): Promise<Result> {
  const ph = await c.db.first("SELECT * FROM photos WHERE id = ?", c.p[0]);
  const fam = who.familyId ?? who.family_id;
  const ours = ph && await c.db.first(
    "SELECT 1 AS y FROM children WHERE id = ? AND family_id = ? UNION SELECT 1 AS y FROM members WHERE parent_id = ? AND family_id = ?",
    ph.owner, fam, ph.owner, fam);
  if (!ph || !ours) throw new HttpError(404, "No such picture.");
  const bytes = Uint8Array.from(atob(ph.data), (ch) => ch.charCodeAt(0));
  return [200, new Response(bytes, { headers: {
    "Content-Type": "image/jpeg", "Cache-Control": "private, max-age=31536000, immutable", "X-Content-Type-Options": "nosniff",
  } })];
}

async function setMyPhoto(c: Ctx, who: Parent): Promise<Result> {
  const id = await savePhoto(c, who.id, c.body.photo);
  await c.db.run("UPDATE parents SET photo = ? WHERE id = ?", id, who.id);
  await dropPhoto(c, who.photo);
  return [200, { photo: id }];
}

async function removeMyPhoto(c: Ctx, who: Parent): Promise<Result> {
  await c.db.run("UPDATE parents SET photo = NULL WHERE id = ?", who.id);
  await dropPhoto(c, who.photo);
  return [200, { photo: null }];
}

async function setChildPhoto(c: Ctx, who: Parent): Promise<Result> {
  const ch = await childOf(c, who, c.p[0]);
  const id = await savePhoto(c, ch.id, c.body.photo);
  await c.db.run("UPDATE children SET photo = ? WHERE id = ?", id, ch.id);
  await dropPhoto(c, ch.photo);
  return [200, { photo: id }];
}

async function removeChildPhoto(c: Ctx, who: Parent): Promise<Result> {
  const ch = await childOf(c, who, c.p[0]);
  await c.db.run("UPDATE children SET photo = NULL WHERE id = ?", ch.id);
  await dropPhoto(c, ch.photo);
  return [200, { photo: null }];
}

/**
 * A child asking, from their phone, to change their name or picture: it waits for a parent, like a request for
 * more time. One change waits at a time; asking again replaces it.
 */
async function askProfile(c: Ctx, dev: Row): Promise<Result> {
  const ch = await c.db.first("SELECT * FROM children WHERE id = ?", dev.child_id);
  if (!ch) throw new HttpError(401, "This phone is no longer linked.");
  if (!readPolicy(ch.policy).phone.requests) throw new HttpError(403, "Your parent turned off requests.");
  if (await tooMany(c, "request:" + dev.id, 30, HOUR)) throw new HttpError(429, "That's a lot of requests. Wait a while before asking again.");
  const name = text(c.body.name, 40);
  const photo = c.body.photo ? photoData(c.body.photo) : null; // checked before anything's replaced
  const detail: Record<string, unknown> = {};
  if (name && name !== ch.name) detail.name = name;
  if (!photo && c.body.removePhoto === true && ch.photo) detail.removePhoto = true;
  if (!photo && !Object.keys(detail).length) throw new HttpError(400, "Change your name or picture first.");
  await failed(c, "request:" + dev.id);
  for (const old of await c.db.all("SELECT id, detail FROM requests WHERE child_id = ? AND kind = 'profile' AND status = 'pending'", ch.id)) {
    try { await dropPhoto(c, JSON.parse(old.detail).photo) } catch { /* ignore */ }
    await c.db.run("DELETE FROM requests WHERE id = ?", old.id);
  }
  if (photo) detail.photo = await savePhoto(c, ch.id, photo);
  const r = await c.db.run("INSERT INTO requests (family_id, child_id, device_id, kind, detail, note, status, created_at) VALUES (?, ?, ?, 'profile', ?, NULL, 'pending', ?)",
    dev.family_id, ch.id, dev.id, JSON.stringify(detail), c.now);
  return [201, { id: r.lastId }];
}

async function childOf(c: Ctx, who: Parent, id: string): Promise<Row> {
  const r = await c.db.first("SELECT * FROM children WHERE id = ? AND family_id = ?", id, who.familyId);
  if (!r) throw new HttpError(404, "No such child.");
  return r;
}

async function deviceOf(c: Ctx, who: Parent, id: string): Promise<Row> {
  const r = await c.db.first("SELECT * FROM devices WHERE id = ? AND family_id = ?", id, who.familyId);
  if (!r) throw new HttpError(404, "No such phone.");
  return r;
}

/** How long a parent's look at the live map keeps phones sending where they are, unless it's looked at again. */
const LIVE_FOR = MIN;

/**
 * Tells phones to check in now (a parent locked one, asked it to play a sound, changed its rules...), rather than at
 * their next check. Only Android phones that gave a push address; it's sent after the parent has their answer.
 */
async function wake(c: Ctx, where: { child?: string; device?: string; rows?: Row[] }, why: string): Promise<void> {
  const push = c.push;
  if (!push) return;
  const rows = where.rows ?? (where.device
    ? await c.db.all("SELECT id, push_token FROM devices WHERE id = ? AND push_token IS NOT NULL", where.device)
    : await c.db.all("SELECT id, push_token FROM devices WHERE child_id = ? AND push_token IS NOT NULL", where.child));
  const targets = rows.filter((r) => r.push_token);
  if (!targets.length) return;
  c.later((async () => {
    for (const r of targets) {
      if (await push.send(r.push_token, { kind: "sync", why }) === "gone") {
        await c.db.run("UPDATE devices SET push_token = NULL WHERE id = ? AND push_token = ?", r.id, r.push_token);
      }
    }
  })());
}

/** Alerts that show in a family's Alerts Today, and so reach parents' phones at once: all but the "info" ones. */
const urgent = (level: string) => level !== "info";

/**
 * Tells every parent's phone in the family to check for alerts now (an SOS, or an alert that shows in Alerts Today),
 * rather than at its next check, which can be many minutes away. The message says only that: no names, no words,
 * nothing about the alert. Only Android phones that gave a push address; it's sent after the child's phone has its
 * answer. Kept for an hour if a phone is offline, and a newer one replaces an older one still waiting.
 */
async function tellParents(c: Ctx, familyId: string): Promise<void> {
  const push = c.push;
  if (!push) return;
  const rows = await c.db.all(
    `SELECT DISTINCT s.push_token FROM sessions s JOIN members m ON m.parent_id = s.parent_id
     WHERE m.family_id = ? AND s.push_token IS NOT NULL AND s.last_used >= ?`, familyId, c.now - KEEP.sessions);
  const targets = rows.map((r) => r.push_token as string).filter(Boolean);
  if (!targets.length) return;
  c.later(Promise.all(targets.map(async (token) => {
    if (await push.send(token, { kind: "alerts" }, { ttl: HOUR / 1000, collapse: "alerts" }) === "gone") {
      await c.db.run("UPDATE sessions SET push_token = NULL WHERE push_token = ?", token);
    }
  })));
}

// ---- shapes sent to the apps -----------------------------------------------------------------------

function deviceJson(d: Row) {
  let status = null;
  try { status = d.status ? JSON.parse(d.status) : null } catch { /* ignore */ }
  return {
    id: d.id, childId: d.child_id, name: d.name, platform: d.platform, model: d.model, osVersion: d.os_version,
    appVersion: d.app_version, timezone: d.timezone, status, locked: !!d.locked, createdAt: d.created_at, lastSeen: d.last_seen,
  };
}

function childJson(ch: Row) {
  return { id: ch.id, name: ch.name, birthYear: ch.birth_year, birthDate: ch.birth_date ?? null, color: ch.color, photo: ch.photo ?? null, createdAt: ch.created_at };
}

/**
 * What an alert is about, as Bark shows it: the phones say for the newer kinds (drugs, violence...); older alerts and
 * the rest are worked out from how serious it was and where it came from.
 */
export const CATEGORIES = new Set(["bullying", "mental_health", "eating", "sexual", "drugs", "violence", "grooming",
  "nudity", "sos", "places", "notice"]);
const EATING = /pro ?ana|pro ?mia|thinspo|meanspo|starv|purg|throw up|make myself (sick|vomit)/i;
export function categoryOf(level: string, kind: string | null, reason: string | null, given?: unknown): string {
  if (typeof given === "string" && CATEGORIES.has(given)) return given;
  if (level === "sos" || kind === "sos") return "sos";
  if (kind === "place") return "places";
  if (kind === "photo") return "nudity";
  if (level === "info") return "notice";
  if (level === "wellbeing") return EATING.test(reason ?? "") ? "eating" : "mental_health";
  if (kind === "search") return "sexual";
  return "bullying";
}

/**
 * Whether [who], the name a phone put on a message, is really the child: their name in ReThink (or its first word,
 * as apps often show a full name), or what apps call their own account ("You"). A message isn't "to" or "from"
 * the child themselves: that's the phone having read the child's own name off the screen, or their own reply in a
 * notification taken as one they got.
 */
function isChildsOwnName(who: string | null | undefined, child: string | null | undefined): boolean {
  const w = (who ?? "").trim().toLowerCase().replace(/\s+/g, " ");
  if (!w) return false;
  if (w === "you" || w === "me") return true;
  const c = (child ?? "").trim().toLowerCase().replace(/\s+/g, " ");
  return !!c && (w === c || (w.split(" ").length <= 3 && w.split(" ")[0] === c.split(" ")[0]));
}

function alertJson(a: Row) {
  // (Alerts saved before this was checked on arrival are put right as they're read.)
  const own = isChildsOwnName(a.recipient, a.child_name) && (a.kind === "incoming" || !a.kind);
  return {
    id: a.id, level: a.level, score: a.score, reason: a.reason, message: a.message, appName: a.app_name,
    appPackage: a.app_package, appIcon: !!a.has_icon, recipient: own ? null : a.recipient, occurredAt: a.occurred_at, receivedAt: a.received_at,
    childId: a.child_id, childName: a.child_name ?? null, childPhoto: a.child_photo ?? null, deviceId: a.device_id,
    deviceName: a.device_name ?? null, platform: a.platform ?? null, kind: own ? "sent" : a.kind || "sent", lat: a.lat ?? null, lon: a.lon ?? null,
    category: a.category || categoryOf(a.level, a.kind, a.reason), seen: a.seen_at != null, saved: !!a.saved,
    helpful: a.helpful == null ? null : !!a.helpful,
  };
}

function requestJson(r: Row) {
  let detail = {};
  try { detail = JSON.parse(r.detail) } catch { /* ignore */ }
  return {
    id: r.id, childId: r.child_id, childName: r.child_name ?? null, deviceId: r.device_id, kind: r.kind, detail,
    note: r.note, status: r.status, createdAt: r.created_at, decidedAt: r.decided_at,
  };
}

async function childTimezone(c: Ctx, childId: string): Promise<string | null> {
  const r = await c.db.first("SELECT timezone FROM devices WHERE child_id = ? AND timezone IS NOT NULL ORDER BY last_seen DESC LIMIT 1", childId);
  return r?.timezone ?? null;
}

async function minutesOn(c: Ctx, childId: string, day: string): Promise<number> {
  const r = await c.db.first(
    `SELECT COALESCE(SUM(u.minutes), 0) AS m FROM usage u JOIN devices d ON d.id = u.device_id WHERE d.child_id = ? AND u.day = ?`,
    childId, day);
  return r?.m ?? 0;
}

async function addAlert(c: Ctx, dev: Row, level: string, message: string,
  extra: { reason?: string; kind?: string; lat?: number | null; lon?: number | null; at?: number } = {}) {
  const reason = text(extra.reason, 100) || null;
  const r = await c.db.run(
    `INSERT INTO alerts (family_id, child_id, device_id, level, message, reason, kind, lat, lon, received_at, occurred_at, category)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    dev.family_id, dev.child_id, dev.id, level, message, reason, extra.kind ?? null,
    extra.lat ?? null, extra.lon ?? null, c.now, extra.at ?? c.now, categoryOf(level, extra.kind ?? null, reason));
  return r.lastId;
}

// ---- accounts --------------------------------------------------------------------------------------

/** What a new account needs, checked before a code is sent and again when the account is made. */
function newAccount(c: Ctx): { email: string; name: string; password: string } {
  if (c.body.acceptTerms !== true) throw new HttpError(400, "Agree to the Terms of Service and Privacy Policy to create an account.");
  const email = cleanEmail(c.body.email);
  return { email, name: need(c.body.name, 60, "Your name"), password: checkPassword(c.body.password, email) };
}

async function notTaken(c: Ctx, email: string): Promise<void> {
  if (await c.db.first("SELECT 1 FROM parents WHERE email = ?", email)) throw new HttpError(409, "There's already an account with this email. Sign in instead.");
}

/**
 * A new account, step 1: email a 6-digit code to show the email is the parent's. Nothing is kept but the code's
 * hash: the name and password come again with the code.
 */
async function signUpCode(c: Ctx): Promise<Result> {
  const { email, name } = newAccount(c);
  const key = "signup-code:" + email, here = "signup:" + c.ip;
  await guard(c, "Too many codes asked for. Wait an hour and try again.",
    { key, captchaAfter: 2, max: 5, window: HOUR }, { key: here, captchaAfter: 3, max: 20, window: HOUR });
  await notTaken(c, email);
  await failed(c, key, here); // counts codes asked for, not only failures
  if (!c.mail) throw new HttpError(503, "ReThink can't send emails yet, so new accounts can't be made. Try again later.");
  const code = randomDigits(6);
  await c.db.run(
    `INSERT INTO signup_codes (email, code_hash, expires_at, tries) VALUES (?, ?, ?, 0)
     ON CONFLICT(email) DO UPDATE SET code_hash = excluded.code_hash, expires_at = excluded.expires_at, tries = 0`,
    email, await sha256(`${email}:${code}`), c.now + CODE_FOR);
  const first = name.split(/\s+/)[0];
  const sent = await c.mail.send(email, `${code} is your ReThink code`,
    `Hi ${first},\n\nYour code to finish creating your ReThink account is ${code}. It works for 15 minutes.\n\n` +
    `If you didn't ask for it, ignore this email: no account will be made.\n\nReThink`,
    codeEmail(first, code, "Here's your code to finish creating your ReThink account. It works for 15 minutes.",
      "If you didn't ask for it, ignore this email: no account will be made."));
  if (!sent) throw new HttpError(502, "The email couldn't be sent. Try again in a minute.");
  return ok;
}

/** A new account, step 2: the code from the email, with the name, email and password again. */
async function signUp(c: Ctx): Promise<Result> {
  const { email, name, password } = newAccount(c);
  const key = "signup-try:" + email, here = "signup-try-ip:" + c.ip;
  await guard(c, "Too many tries. Wait an hour, then ask for a new code.",
    { key, captchaAfter: 3, max: 10, window: HOUR }, { key: here, captchaAfter: 10, max: 50, window: HOUR });
  await notTaken(c, email);
  const code = text(c.body.code, 20).replace(/\D/g, "");
  if (!code) throw new HttpError(400, "Enter the 6-digit code we emailed you.");
  const row = await c.db.first("SELECT * FROM signup_codes WHERE email = ?", email);
  const usable = row && row.expires_at >= c.now && row.tries < 5;
  if (!usable || !sameText(await sha256(`${email}:${code}`), row.code_hash)) {
    await failed(c, key, here);
    if (usable) await c.db.run("UPDATE signup_codes SET tries = tries + 1 WHERE email = ?", email);
    throw new HttpError(401, row && !usable ? "That code has run out. Ask for a new one." : "That code isn't right. Check the email and try again.");
  }
  await c.db.run("DELETE FROM signup_codes WHERE email = ?", email);
  await forgive(c, key);
  const id = randomId(), family = randomId();
  // Alert emails and the weekly email are on from the start (each has an Unsubscribe link).
  await c.db.run(`INSERT INTO parents (id, email, name, password, recovery, created_at, terms_at, email_alerts, weekly_email)
    VALUES (?, ?, ?, ?, '', ?, ?, 1, 1)`, id, email, name, await hashPassword(password), c.now, c.now);
  const familyName = text(c.body.familyName, 60) || `${name.split(/\s+/)[0]}'s Family`;
  await c.db.run("INSERT INTO families (id, name, created_at) VALUES (?, ?, ?)", family, familyName, c.now);
  await c.db.run("INSERT INTO members (family_id, parent_id, role) VALUES (?, ?, 'organiser')", family, id);
  const token = await newSession(c, id);
  return [201, { token, me: { id, email, name, role: "organiser" } }];
}

async function signIn(c: Ctx): Promise<Result> {
  const email = cleanEmail(c.body.email);
  const key = "login:" + email, here = "login-ip:" + c.ip;
  await guard(c, "Too many tries. Wait 15 minutes and try again.",
    { key, captchaAfter: 3, max: 10, window: 15 * MIN }, { key: here, captchaAfter: 10, max: 50, window: 15 * MIN });
  const p = await c.db.first("SELECT p.*, m.role FROM parents p JOIN members m ON m.parent_id = p.id WHERE p.email = ?", email);
  const password = typeof c.body.password === "string" ? c.body.password : "";
  // No account: check the password against a made-up one anyway, so the answer takes as long as a wrong password.
  if (!(await verifyPassword(password, p?.password ?? await (dummyHash ??= hashPassword(randomToken())))) || !p) {
    await failed(c, key, here);
    throw new HttpError(401, "That email and password don't match.");
  }
  await forgive(c, key);
  const token = await newSession(c, p.id);
  return [200, { token, me: { id: p.id, email: p.email, name: p.name, role: p.role } }];
}

let dummyHash: Promise<string> | null = null;

// ---- Sign in with Google -------------------------------------------------------------------------
//
// The same for the website and the apps: the app opens /v1/auth/google/start (in the browser), Google asks the parent
// which account, and sends them back to /v1/auth/google/callback, which hands the app a one-time code. The app then
// swaps the code for a sign-in with /v1/auth/google/finish, showing the secret whose hash it gave at the start, so a
// code caught by anything else is no use. A new account needs the terms agreed to, as with a password.

const GOOGLE_APPS = new Set(["web", "android", "ios", "desktop"]);
const GOOGLE_FOR = 10 * MIN;

async function b64urlSha256(s: string): Promise<string> {
  const d = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)));
  return btoa(String.fromCharCode(...d)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

/** What the sign-in pages need to know: whether to show the Google button. */
async function authOptions(c: Ctx): Promise<Result> {
  return [200, { google: !!c.google }];
}

async function googleStart(c: Ctx): Promise<Result> {
  if (!c.google) return [200, mailPage("Sign in with Google isn't ready yet", "Use your email and password for now.", undefined, 503)];
  const app = c.q.get("app") ?? "", state = c.q.get("state") ?? "", challenge = c.q.get("challenge") ?? "";
  const port = Number(c.q.get("port") ?? 0);
  if (!GOOGLE_APPS.has(app) || !/^[A-Za-z0-9_-]{16,100}$/.test(state) || !/^[A-Za-z0-9_-]{43}$/.test(challenge)
    || (app === "desktop" && !(Number.isInteger(port) && port >= 1024 && port <= 65535))) {
    return [400, mailPage("That link isn't right", "Go back to ReThink and choose Continue with Google again.", undefined, 400)];
  }
  try {
    await guard(c, "Too many tries. Wait 15 minutes and try again.", { key: "google-ip:" + c.ip, captchaAfter: 1000, max: 60, window: 15 * MIN });
  } catch (e) {
    if (e instanceof HttpError) return [e.status, mailPage("Too many tries", e.message, undefined, e.status)];
    throw e;
  }
  await failed(c, "google-ip:" + c.ip); // counts sign-ins started
  const id = randomToken("", 24);
  await c.db.run(`INSERT INTO google_signins (state, app, port, client_state, challenge, terms, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)`,
    id, app, app === "desktop" ? port : null, state, challenge, c.q.get("terms") === "1" ? 1 : 0, c.now);
  const to = new URL(c.google.authorize ?? "https://accounts.google.com/o/oauth2/v2/auth", c.origin);
  to.search = new URLSearchParams({ client_id: c.google.clientId, redirect_uri: c.origin + "/v1/auth/google/callback", response_type: "code",
    scope: "openid email profile", state: id, prompt: "select_account" }).toString();
  return [302, Response.redirect(to.toString(), 302)];
}

/** Back to the app that started the sign-in, with its one-time code or what went wrong. */
function googleBack(c: Ctx, row: Row, answer: Record<string, string>): Response {
  const q = new URLSearchParams({ ...answer, state: row.client_state }).toString();
  if (row.app === "web") return Response.redirect(`${c.origin}/dashboard#google&${q}`, 302);
  if (row.app === "desktop") return Response.redirect(`http://127.0.0.1:${row.port}/google?${q}`, 302);
  // The phone's app is opened by its own address, straight from Google's redirect, so the browser lets it open the app.
  const to = `rethink://auth?${q}`;
  return new Response(`<!doctype html><meta charset="utf-8"><a href="${esc(to)}">Back to ReThink</a>`, { status: 302, headers: {
    Location: to, "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store", "Referrer-Policy": "no-referrer" } });
}

async function googleCallback(c: Ctx): Promise<Result> {
  const row = await c.db.first("SELECT * FROM google_signins WHERE state = ? AND code_hash IS NULL", c.q.get("state") ?? "");
  if (!row || row.created_at < c.now - GOOGLE_FOR || !c.google) {
    return [400, mailPage("That sign-in has run out", "Go back to ReThink and choose Continue with Google again.", undefined, 400)];
  }
  const back = async (error: string) => { await c.db.run("DELETE FROM google_signins WHERE state = ?", row.state); return [200, googleBack(c, row, { error })] as Result; };
  const code = c.q.get("code");
  if (!code) return back("cancelled");
  const g = await c.google.exchange(code, c.origin + "/v1/auth/google/callback").catch(() => null);
  if (!g || !g.sub || !g.emailVerified || !g.email.includes("@")) return back("google");
  const email = cleanEmail(g.email);
  let p = await c.db.first("SELECT id, google_sub FROM parents WHERE google_sub = ?", g.sub)
    ?? await c.db.first("SELECT id, google_sub FROM parents WHERE email = ?", email);
  if (p && !p.google_sub) await c.db.run("UPDATE parents SET google_sub = ? WHERE id = ?", g.sub, p.id);
  if (!p) {
    if (!row.terms) return back("terms");
    // A new account, with the name Google gives, and a password nobody knows (Forgot Password sets one).
    const id = randomId(), family = randomId(), name = g.name.trim() || email.split("@")[0].slice(0, 60);
    await c.db.run(`INSERT INTO parents (id, email, name, password, recovery, created_at, terms_at, email_alerts, weekly_email, google_sub, password_set)
      VALUES (?, ?, ?, ?, '', ?, ?, 1, 1, ?, 0)`, id, email, name, await hashPassword(randomToken()), c.now, c.now, g.sub);
    await c.db.run("INSERT INTO families (id, name, created_at) VALUES (?, ?, ?)", family, `${name.split(/\s+/)[0]}'s Family`, c.now);
    await c.db.run("INSERT INTO members (family_id, parent_id, role) VALUES (?, ?, 'organiser')", family, id);
    p = { id };
  }
  const handoff = randomToken("", 24);
  await c.db.run("UPDATE google_signins SET code_hash = ?, parent_id = ? WHERE state = ?", await sha256(handoff), p.id, row.state);
  return [200, googleBack(c, row, { code: handoff })];
}

async function googleFinish(c: Ctx): Promise<Result> {
  const key = "google-finish:" + c.ip;
  await guard(c, "Too many tries. Wait 15 minutes and try again.", { key, captchaAfter: 1000, max: 30, window: 15 * MIN });
  const code = text(c.body.code, 100), verifier = text(c.body.verifier, 200);
  const row = code ? await c.db.first("SELECT * FROM google_signins WHERE code_hash = ?", await sha256(code)) : null;
  if (row) await c.db.run("DELETE FROM google_signins WHERE state = ?", row.state); // once only
  if (!row || row.created_at < c.now - GOOGLE_FOR || !verifier || !sameText(await b64urlSha256(verifier), row.challenge)) {
    await failed(c, key);
    throw new HttpError(401, "That Google sign-in didn't work. Try again.");
  }
  const p = await c.db.first("SELECT p.*, m.role FROM parents p JOIN members m ON m.parent_id = p.id WHERE p.id = ?", row.parent_id);
  if (!p) throw new HttpError(401, "That Google sign-in didn't work. Try again.");
  const token = await newSession(c, p.id);
  return [200, { token, me: { id: p.id, email: p.email, name: p.name, role: p.role } }];
}

/** A forgotten password, step 1: email a 6-digit code. The answer is the same whether or not there's an account. */
async function resetStart(c: Ctx): Promise<Result> {
  const email = cleanEmail(c.body.email);
  const key = "reset:" + email, here = "reset-ip:" + c.ip;
  await guard(c, "Too many codes asked for. Wait an hour and try again.",
    { key, captchaAfter: 2, max: 5, window: HOUR }, { key: here, captchaAfter: 5, max: 30, window: HOUR });
  await failed(c, key, here); // counts codes asked for, not only failures
  if (!c.mail) throw new HttpError(503, "ReThink can't send emails yet, so passwords can't be reset. Try again later.");
  const p = await c.db.first("SELECT id, name FROM parents WHERE email = ?", email);
  if (p) {
    const code = randomDigits(6);
    await c.db.run(
      `INSERT INTO reset_codes (parent_id, code_hash, expires_at, tries) VALUES (?, ?, ?, 0)
       ON CONFLICT(parent_id) DO UPDATE SET code_hash = excluded.code_hash, expires_at = excluded.expires_at, tries = 0`,
      p.id, await sha256(`${p.id}:${code}`), c.now + CODE_FOR);
    const first = String(p.name).split(/\s+/)[0];
    const sent = await c.mail.send(email, `${code} is your ReThink code`,
      `Hi ${first},\n\nYour code to reset your ReThink password is ${code}. It works for 15 minutes.\n\n` +
      `If you didn't ask for it, ignore this email: your password hasn't changed.\n\nReThink`,
      codeEmail(first, code, "Here's your code to reset your ReThink password. It works for 15 minutes.",
        "If you didn't ask for it, ignore this email: your password hasn't changed."));
    if (!sent) throw new HttpError(502, "The email couldn't be sent. Try again in a minute.");
  }
  return ok;
}

const CODE_FOR = 15 * MIN;

/** An email with a code (a new account, a forgotten password), in plain black and white. */
function codeEmail(first: string, code: string, says: string, otherwise: string): string {
  const esc = (t: string) => t.replace(/[&<>"]/g, (ch) => `&#${ch.charCodeAt(0)};`);
  return `<!doctype html><html><body style="margin:0;padding:32px 16px;background:#f4f5f7;font-family:-apple-system,Roboto,Helvetica,Arial,sans-serif;color:#111">
<div style="max-width:440px;margin:0 auto;background:#fff;border-radius:24px;padding:32px">
<p style="margin:0 0 16px;font-size:16px">Hi ${esc(first)},</p>
<p style="margin:0 0 24px;font-size:16px;line-height:1.5">${esc(says)}</p>
<p style="margin:0 0 24px;font-size:36px;font-weight:600;letter-spacing:8px;text-align:center">${code}</p>
<p style="margin:0;font-size:14px;line-height:1.5;color:#5e6573">${esc(otherwise)}</p>
</div></body></html>`;
}

/** A forgotten password, step 2: the code from the email and a new password. Signs out everywhere else. */
async function resetFinish(c: Ctx): Promise<Result> {
  const email = cleanEmail(c.body.email);
  const password = checkPassword(c.body.newPassword, email);
  const key = "reset-try:" + email, here = "reset-try-ip:" + c.ip;
  await guard(c, "Too many tries. Wait an hour, then ask for a new code.",
    { key, captchaAfter: 3, max: 10, window: HOUR }, { key: here, captchaAfter: 10, max: 50, window: HOUR });
  const code = text(c.body.code, 20).replace(/\D/g, "");
  const p = await c.db.first("SELECT p.*, m.role FROM parents p JOIN members m ON m.parent_id = p.id WHERE p.email = ?", email);
  const row = p ? await c.db.first("SELECT * FROM reset_codes WHERE parent_id = ?", p.id) : null;
  const usable = row && row.expires_at >= c.now && row.tries < 5;
  if (!p || !usable || !sameText(await sha256(`${p.id}:${code}`), row.code_hash)) {
    await failed(c, key, here);
    if (usable) await c.db.run("UPDATE reset_codes SET tries = tries + 1 WHERE parent_id = ?", p.id);
    throw new HttpError(401, row && !usable ? "That code has run out. Ask for a new one." : "That code isn't right. Check the email and try again.");
  }
  await c.db.run("DELETE FROM reset_codes WHERE parent_id = ?", p.id);
  await c.db.run("UPDATE parents SET password = ?, password_set = 1 WHERE id = ?", await hashPassword(password), p.id);
  await c.db.run("DELETE FROM sessions WHERE parent_id = ?", p.id);
  await forgive(c, key);
  await forgive(c, "login:" + email);
  const token = await newSession(c, p.id);
  return [200, { token, me: { id: p.id, email: p.email, name: p.name, role: p.role } }];
}

async function signOut(c: Ctx): Promise<Result> {
  await c.db.run("DELETE FROM sessions WHERE token_hash = ?", await sha256(bearer(c.req)));
  return ok;
}

const meJson = (who: Parent) => ({ id: who.id, email: who.email, name: who.name, role: who.role, photo: who.photo,
  emailAlerts: who.emailAlerts, weeklyEmail: who.weeklyEmail, passcodeVersion: who.passcodeVersion });

async function me(c: Ctx, who: Parent): Promise<Result> {
  return [200, { me: meJson(who) }];
}

/**
 * A parent's passcode for opening ReThink, carried over to each phone they sign in on. Only a slow, salted hash is
 * kept, of the passcode keyed with a secret that isn't in the database: four digits alone would be quick to try one by
 * one from a copy of the database. Off (each phone keeps its own, as before) until that secret is set.
 */
async function passcodeKey(c: Ctx, code: unknown): Promise<string> {
  if (!c.pepper) throw new HttpError(503, "Passcodes don't carry over between phones yet.");
  if (typeof code !== "string" || !/^\d{4}$/.test(code)) throw new HttpError(400, "A passcode is 4 digits.");
  return hmac(c.pepper, "passcode:" + code);
}

/** A phone's new passcode (just made, or changed): the other phones take it at their next look (passcodeVersion). */
async function setPasscode(c: Ctx, who: Parent): Promise<Result> {
  const stored = await hashPassword(await passcodeKey(c, c.body.passcode));
  await c.db.run("UPDATE parents SET passcode_hash = ?, passcode_version = passcode_version + 1 WHERE id = ?", stored, who.id);
  const r = await c.db.first("SELECT passcode_version FROM parents WHERE id = ?", who.id);
  return [200, { version: r?.passcode_version ?? 0 }];
}

/** Is this the passcode? From a phone just signed in on, or one whose passcode was changed on another. 10 wrong an hour. */
async function checkPasscode(c: Ctx, who: Parent): Promise<Result> {
  const key = await passcodeKey(c, c.body.passcode);
  const tries = "passcode:" + who.id;
  if (await tooMany(c, tries, 10, HOUR)) throw new HttpError(429, "Too many tries. Try again in an hour, or choose a new passcode.");
  const r = await c.db.first("SELECT passcode_hash, passcode_version FROM parents WHERE id = ?", who.id);
  if (!r?.passcode_hash) throw new HttpError(404, "There's no passcode to check yet.");
  if (!(await verifyPassword(key, r.passcode_hash))) {
    await failed(c, tries);
    throw new HttpError(403, "Wrong passcode. Try again.");
  }
  return [200, { ok: true, version: r.passcode_version }];
}

/**
 * A parent's phone giving its push address (Firebase's, for this copy of the app), so an SOS or a worrying alert
 * reaches it in seconds. It's kept with this sign-in, so signing out forgets it. An empty one (or DELETE) takes it away.
 */
async function setMyPush(c: Ctx, _who: Parent): Promise<Result> {
  const given = c.req.method === "DELETE" ? "" : c.body.token ?? "";
  if (typeof given !== "string" || given.length > 4096) throw new HttpError(400, "That isn't a push address.");
  const token = given.trim(), hash = await sha256(bearer(c.req));
  // One copy of the app, one sign-in that gets them: an older sign-in on the same phone stops, so nothing comes twice.
  if (token) await c.db.run("UPDATE sessions SET push_token = NULL WHERE push_token = ? AND token_hash != ?", token, hash);
  await c.db.run("UPDATE sessions SET push_token = ? WHERE token_hash = ?", token || null, hash);
  return ok;
}

/** A parent's name and email. A new email needs their password, so someone at an unlocked computer can't take the account. */
async function updateMe(c: Ctx, who: Parent): Promise<Result> {
  const name = text(c.body.name, 60) || who.name;
  let email = who.email;
  if (typeof c.body.email === "string" && c.body.email.trim().toLowerCase() !== who.email.toLowerCase()) {
    email = cleanEmail(c.body.email);
    await passwordAgain(c, who, c.body.password, "Enter your current password to change your email.");
    if (await c.db.first("SELECT id FROM parents WHERE email = ? AND id != ?", email, who.id)) throw new HttpError(409, "Another account already uses that email.");
  }
  // The emails they get: one for each worrying alert, and the week on Sundays.
  const emailAlerts = typeof c.body.emailAlerts === "boolean" ? c.body.emailAlerts : who.emailAlerts;
  const weeklyEmail = typeof c.body.weeklyEmail === "boolean" ? c.body.weeklyEmail : who.weeklyEmail;
  await c.db.run("UPDATE parents SET name = ?, email = ?, email_alerts = ?, weekly_email = ? WHERE id = ?",
    name, email, emailAlerts ? 1 : 0, weeklyEmail ? 1 : 0, who.id);
  // The family's name is made from the first name of the parent who set it up ("Sam's Family"): it follows theirs
  // whenever they save it, so it catches up even if it was left behind before. One the family chose stays.
  if (who.role === "organiser") {
    const fam = await c.db.first("SELECT name FROM families WHERE id = ?", who.familyId);
    const made = `${name.split(/\s+/)[0]}'s Family`;
    if (fam && /^.+['’]s Family$/.test(fam.name) && fam.name !== made) {
      await c.db.run("UPDATE families SET name = ? WHERE id = ?", made, who.familyId);
    }
  }
  return [200, { me: meJson({ ...who, name, email, emailAlerts, weeklyEmail }) }];
}

/**
 * A signed-in parent's password, asked again before a big change (email, password, deleting the account), so someone
 * at an unlocked phone or computer can't. Wrong guesses are limited like signing in.
 */
async function passwordAgain(c: Ctx, who: Parent, given: unknown, wrong: string): Promise<void> {
  const key = "password:" + who.id;
  await guard(c, "Too many tries. Wait an hour and try again.", { key, captchaAfter: 3, max: 10, window: HOUR });
  const p = await c.db.first("SELECT password, password_set FROM parents WHERE id = ?", who.id);
  if (p && !p.password_set) throw new HttpError(403, "Your account uses Sign in with Google, so it doesn't have a password yet. Sign out, choose Forgot Password, and set one first.");
  if (!p || typeof given !== "string" || !(await verifyPassword(given, p.password))) {
    await failed(c, key);
    throw new HttpError(403, wrong);
  }
  await forgive(c, key);
}

async function changePassword(c: Ctx, who: Parent): Promise<Result> {
  await passwordAgain(c, who, c.body.current, "Your current password isn't right.");
  await c.db.run("UPDATE parents SET password = ?, password_set = 1 WHERE id = ?", await hashPassword(checkPassword(c.body.password, who.email)), who.id);
  await c.db.run("DELETE FROM sessions WHERE parent_id = ? AND token_hash != ?", who.id, await sha256(bearer(c.req)));
  return ok;
}

/** Everything ReThink keeps about the family, for the parent to download (no passwords, keys or tokens). */
async function exportData(c: Ctx, who: Parent): Promise<Result> {
  const f = who.familyId;
  const fam = await c.db.first("SELECT name, created_at FROM families WHERE id = ?", f);
  const parents = await c.db.all(
    "SELECT p.id, p.name, p.email, m.role, p.created_at FROM members m JOIN parents p ON p.id = m.parent_id WHERE m.family_id = ?", f);
  const sessions = await c.db.all("SELECT label, created_at, last_used FROM sessions WHERE parent_id = ?", who.id);
  const children = await c.db.all("SELECT * FROM children WHERE family_id = ?", f);
  const devices = await c.db.all(
    "SELECT id, child_id, name, platform, model, os_version, app_version, timezone, status, locked, created_at, last_seen FROM devices WHERE family_id = ?", f);
  const inFamily = "device_id IN (SELECT id FROM devices WHERE family_id = ?)";
  const time = (t: unknown) => (typeof t === "number" ? new Date(t).toISOString() : null);
  const picture = async (id: unknown) => {
    const ph = typeof id === "string" ? await c.db.first("SELECT data FROM photos WHERE id = ?", id) : null;
    return ph ? `data:image/jpeg;base64,${ph.data}` : null;
  };
  const myPhoto = await picture(who.photo);
  const childPhotos = await Promise.all(children.map((ch) => picture(ch.photo)));
  return [200, {
    exported: time(c.now),
    note: "Everything ReThink keeps about your family. Alerts are kept 30 days, locations 7 days and screen time 35 days.",
    you: { ...parents.find((p) => p.id === who.id), created_at: time(parents.find((p) => p.id === who.id)?.created_at), photo: myPhoto, signedIn: sessions.map((s) => ({ device: s.label, since: time(s.created_at), lastUsed: time(s.last_used) })) },
    family: { name: fam?.name, created: time(fam?.created_at), parents: parents.map((p) => ({ name: p.name, email: p.email, role: p.role })) },
    children: children.map((ch, i) => ({ id: ch.id, name: ch.name, birthYear: ch.birth_year, birthDate: ch.birth_date ?? null, photo: childPhotos[i], created: time(ch.created_at), rules: readPolicy(ch.policy) })),
    phones: devices.map((d) => {
      let status = {};
      try { status = d.status ? JSON.parse(d.status) : {} } catch { /* ignore */ }
      return { id: d.id, childId: d.child_id, name: d.name, platform: d.platform, model: d.model, osVersion: d.os_version,
        appVersion: d.app_version, timezone: d.timezone, status, locked: !!d.locked, linked: time(d.created_at), lastSeen: time(d.last_seen) };
    }),
    alerts: (await c.db.all(`${ALERTS_SQL} WHERE a.family_id = ? ORDER BY a.id`, f)).map((a) => ({ ...alertJson(a), occurredAt: time(a.occurred_at), receivedAt: time(a.received_at) })),
    requests: (await c.db.all(`${REQUESTS_SQL} WHERE r.family_id = ? ORDER BY r.id`, f)).map((r) => ({ ...requestJson(r), createdAt: time(r.created_at), decidedAt: time(r.decided_at) })),
    screenTime: await c.db.all(`SELECT device_id, day, package, name, minutes, opens FROM usage WHERE ${inFamily} ORDER BY day, device_id`, f),
    apps: (await c.db.all(`SELECT device_id, package, name, category, first_seen FROM apps WHERE ${inFamily}`, f)).map((a) => ({ ...a, first_seen: time(a.first_seen) })),
    locations: (await c.db.all(`SELECT device_id, at, lat, lon, accuracy FROM locations WHERE ${inFamily} ORDER BY at`, f)).map((l) => ({ ...l, at: time(l.at) })),
  }];
}

async function deleteMe(c: Ctx, who: Parent): Promise<Result> {
  await passwordAgain(c, who, c.body.password, "Enter your password to delete your account.");
  const others = await c.db.first("SELECT COUNT(*) AS n FROM members WHERE family_id = ? AND parent_id != ?", who.familyId, who.id);
  await c.db.run("DELETE FROM photos WHERE owner = ?", who.id);
  if (!others?.n) {
    await c.db.run("DELETE FROM photos WHERE owner IN (SELECT id FROM children WHERE family_id = ?)", who.familyId);
    await c.db.run("DELETE FROM families WHERE id = ?", who.familyId);
  }
  else if (who.role === "organiser") {
    await c.db.run(`UPDATE members SET role = 'organiser' WHERE parent_id =
      (SELECT parent_id FROM members WHERE family_id = ? AND parent_id != ? LIMIT 1)`, who.familyId, who.id);
  }
  await c.db.run("DELETE FROM reset_codes WHERE parent_id = ?", who.id);
  await c.db.run("DELETE FROM parents WHERE id = ?", who.id);
  return ok;
}

// ---- the family ------------------------------------------------------------------------------------

// What the apps check every few seconds while a parent has them open: a short fingerprint of what's changed in the
// family (a new alert or request, one answered, a phone checking in with new screen time, a child or phone added), so
// they fetch the rest, and show it arriving, only when there's something new. A handful of index lookups, nothing more.
async function pulse(c: Ctx, who: Parent): Promise<Result> {
  const f = who.familyId;
  const r = await c.db.first(
    `SELECT (SELECT MAX(id) FROM alerts WHERE family_id = ?) AS a,
            (SELECT MAX(id) FROM requests WHERE family_id = ?) AS r,
            (SELECT COUNT(*) FROM requests WHERE family_id = ? AND status = 'pending') AS p,
            (SELECT MAX(last_seen) FROM devices WHERE family_id = ?) AS d,
            (SELECT COUNT(*) FROM devices WHERE family_id = ?) AS dn,
            (SELECT COUNT(*) FROM children WHERE family_id = ?) AS cn`,
    f, f, f, f, f, f);
  return [200, { v: [r?.a, r?.r, r?.p, r?.d, r?.dn, r?.cn].map((x) => x ?? 0).join(".") }];
}

async function family(c: Ctx, who: Parent): Promise<Result> {
  await noticeQuietPhones(c, who.familyId);
  const fam = await c.db.first("SELECT * FROM families WHERE id = ?", who.familyId);
  const parents = await c.db.all(
    "SELECT p.id, p.name, p.email, p.photo, m.role FROM members m JOIN parents p ON p.id = m.parent_id WHERE m.family_id = ? ORDER BY m.role = 'organiser' DESC, p.created_at",
    who.familyId);
  const children = await c.db.all("SELECT * FROM children WHERE family_id = ? ORDER BY created_at", who.familyId);
  const devices = await c.db.all("SELECT * FROM devices WHERE family_id = ? ORDER BY created_at", who.familyId);
  const pending = await c.db.all("SELECT child_id, COUNT(*) AS n FROM requests WHERE family_id = ? AND status = 'pending' GROUP BY child_id", who.familyId);
  const kids = [];
  for (const ch of children) {
    const tz = devices.find((d) => d.child_id === ch.id && d.timezone)?.timezone ?? null;
    const day = localDay(tz, c.now);
    // Today's, from midnight where the child is, as the website's and apps' "today" are (not the last 24 hours).
    const since = dayStart(tz, c.now);
    const alerts = await c.db.first("SELECT COUNT(*) AS n FROM alerts WHERE child_id = ? AND COALESCE(occurred_at, received_at) >= ? AND level != 'info'", ch.id, since);
    kids.push({
      ...childJson(ch),
      devices: devices.filter((d) => d.child_id === ch.id).map(deviceJson),
      todayMinutes: await minutesOn(c, ch.id, day),
      alertsToday: alerts?.n ?? 0,
      pendingRequests: pending.find((p) => p.child_id === ch.id)?.n ?? 0,
      policy: readPolicy(ch.policy),
    });
  }
  return [200, {
    family: { id: fam?.id, name: fam?.name },
    me: meJson(who),
    parents, children: kids,
  }];
}

async function renameFamily(c: Ctx, who: Parent): Promise<Result> {
  await c.db.run("UPDATE families SET name = ? WHERE id = ?", need(c.body.name, 60, "A family name"), who.familyId);
  return ok;
}

async function invite(c: Ctx, who: Parent): Promise<Result> {
  const code = recoveryKey().slice(0, 9); // XXXX-XXXX
  await c.db.run("INSERT INTO invites (code, family_id, expires_at) VALUES (?, ?, ?)", code, who.familyId, c.now + INVITE_TTL);
  return [201, { code, expiresAt: c.now + INVITE_TTL }];
}

async function join(c: Ctx, who: Parent): Promise<Result> {
  const code = text(c.body.code, 20).toUpperCase();
  await guard(c, "Too many tries. Wait an hour and try again.", { key: "join:" + who.id, captchaAfter: 3, max: 10, window: HOUR });
  const inv = await c.db.first("SELECT * FROM invites WHERE code = ? AND expires_at > ?", code, c.now);
  if (!inv) {
    await failed(c, "join:" + who.id);
    throw new HttpError(404, "That invite code is wrong or has expired.");
  }
  if (inv.family_id === who.familyId) return ok;
  const old = await c.db.first("SELECT COUNT(*) AS n FROM members WHERE family_id = ?", who.familyId);
  const kids = await c.db.first("SELECT COUNT(*) AS n FROM children WHERE family_id = ?", who.familyId);
  if (old?.n === 1 && kids?.n) throw new HttpError(409, "Your own family still has children in it. Remove them first, or invite the other parent into your family instead.");
  await c.db.run("DELETE FROM members WHERE parent_id = ?", who.id);
  if (old?.n === 1) await c.db.run("DELETE FROM families WHERE id = ?", who.familyId);
  await c.db.run("INSERT INTO members (family_id, parent_id, role) VALUES (?, ?, 'parent')", inv.family_id, who.id);
  await c.db.run("DELETE FROM invites WHERE code = ?", code);
  return ok;
}

async function removeParent(c: Ctx, who: Parent): Promise<Result> {
  if (who.role !== "organiser") throw new HttpError(403, "Only the family organiser can remove a parent.");
  const id = c.p[0];
  if (id === who.id) throw new HttpError(400, "To leave, delete your account instead.");
  const r = await c.db.run("DELETE FROM members WHERE family_id = ? AND parent_id = ?", who.familyId, id);
  if (!r.changes) throw new HttpError(404, "No such parent.");
  // They keep their account, in a new family of their own.
  const p = await c.db.first("SELECT name FROM parents WHERE id = ?", id);
  const fam = randomId();
  await c.db.run("INSERT INTO families (id, name, created_at) VALUES (?, ?, ?)", fam, `${String(p?.name ?? "").split(/\s+/)[0]}'s Family`, c.now);
  await c.db.run("INSERT INTO members (family_id, parent_id, role) VALUES (?, ?, 'organiser')", fam, id);
  return ok;
}

// ---- children ---------------------------------------------------------------------------------------

async function addChild(c: Ctx, who: Parent): Promise<Result> {
  const n = await c.db.first("SELECT COUNT(*) AS n FROM children WHERE family_id = ?", who.familyId);
  if ((n?.n ?? 0) >= 20) throw new HttpError(400, "A family can have up to 20 children.");
  const id = randomId();
  const color = COLORS.includes(c.body.color) ? c.body.color : COLORS[(n?.n ?? 0) % COLORS.length];
  const name = need(c.body.name, 40, "A name");
  const date = birthDate(c.body.birthDate, c.now) ?? null;
  const given = num(c.body.birthYear); // older apps send only the year
  const year = date ? Number(date.slice(0, 4)) : given && given > 1990 && given < 2100 ? Math.round(given) : null;
  await c.db.run("INSERT INTO children (id, family_id, name, birth_year, birth_date, color, policy, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
    id, who.familyId, name, year, date, color, JSON.stringify(mergePolicy(c.body.policy, defaultPolicy())), c.now);
  const ch = await childOf(c, who, id);
  return [201, { child: { ...childJson(ch), devices: [], policy: readPolicy(ch.policy) } }];
}

async function getChild(c: Ctx, who: Parent): Promise<Result> {
  const ch = await childOf(c, who, c.p[0]);
  const devices = await c.db.all("SELECT * FROM devices WHERE child_id = ? ORDER BY created_at", ch.id);
  const tz = devices.find((d) => d.timezone)?.timezone ?? null;
  const day = localDay(tz, c.now);
  const location = await c.db.first(
    `SELECT l.*, d.name AS device_name FROM locations l JOIN devices d ON d.id = l.device_id
     WHERE d.child_id = ? ORDER BY l.at DESC LIMIT 1`, ch.id);
  const requests = await c.db.all("SELECT * FROM requests WHERE child_id = ? AND status = 'pending' ORDER BY id DESC", ch.id);
  return [200, {
    child: { ...childJson(ch), devices: devices.map(deviceJson), policy: readPolicy(ch.policy), policyVersion: ch.policy_version },
    today: { day, minutes: await minutesOn(c, ch.id, day), bonusMinutes: ch.bonus_day === day ? ch.bonus_minutes : 0 },
    location: location ? { lat: location.lat, lon: location.lon, accuracy: location.accuracy, at: location.at, deviceName: location.device_name } : null,
    requests: requests.map(requestJson),
  }];
}

async function updateChild(c: Ctx, who: Parent): Promise<Result> {
  const ch = await childOf(c, who, c.p[0]);
  const name = text(c.body.name, 40) || ch.name;
  const color = COLORS.includes(c.body.color) ? c.body.color : ch.color;
  let date: string | null = ch.birth_date ?? null, year: number | null = ch.birth_year;
  const newDate = birthDate(c.body.birthDate, c.now);
  if (newDate !== undefined) {
    date = newDate;
    year = newDate ? Number(newDate.slice(0, 4)) : null;
  } else if (c.body.birthYear === null) {
    date = year = null;
  } else {
    const given = num(c.body.birthYear); // older apps send only the year
    if (given && given > 1990 && given < 2100 && Math.round(given) !== year) { year = Math.round(given); date = null; }
  }
  await c.db.run("UPDATE children SET name = ?, color = ?, birth_year = ?, birth_date = ? WHERE id = ?", name, color, year, date, ch.id);
  if (name !== ch.name) await wake(c, { child: ch.id }, "profile");
  return ok;
}

async function deleteChild(c: Ctx, who: Parent): Promise<Result> {
  await childOf(c, who, c.p[0]);
  const phones = await c.db.all("SELECT id, push_token FROM devices WHERE child_id = ?", c.p[0]);
  await c.db.run("DELETE FROM alerts WHERE child_id = ?", c.p[0]);
  await c.db.run("DELETE FROM unlink_codes WHERE child_id = ?", c.p[0]);
  await c.db.run("DELETE FROM photos WHERE owner = ?", c.p[0]);
  await c.db.run("DELETE FROM children WHERE id = ?", c.p[0]);
  await wake(c, { rows: phones }, "unlinked");
  return ok;
}

async function getPolicy(c: Ctx, who: Parent): Promise<Result> {
  const ch = await childOf(c, who, c.p[0]);
  return [200, { policy: readPolicy(ch.policy), policyVersion: ch.policy_version }];
}

async function setPolicy(c: Ctx, who: Parent): Promise<Result> {
  const ch = await childOf(c, who, c.p[0]);
  const policy = mergePolicy(c.body.policy ?? c.body, readPolicy(ch.policy));
  await c.db.run("UPDATE children SET policy = ?, policy_version = policy_version + 1 WHERE id = ?", JSON.stringify(policy), ch.id);
  await wake(c, { child: ch.id }, "rules");
  return [200, { policy, policyVersion: ch.policy_version + 1 }];
}

/**
 * Adds [minutes] of extra time to the child's day, or takes it back when negative (never below none). It also runs
 * from now (bonus_until), so given at bedtime or in a routine, the child can use their phone for that long then too.
 */
async function giveBonus(c: Ctx, childId: string, minutes: number): Promise<number> {
  const ch = await c.db.first("SELECT * FROM children WHERE id = ?", childId);
  if (!ch) return 0;
  const day = localDay(await childTimezone(c, childId), c.now);
  const given = ch.bonus_day === day ? ch.bonus_minutes : 0;
  if (minutes < 0 && given <= 0) throw new HttpError(400, "No extra time was given today.");
  const total = Math.max(0, Math.min(24 * 60, given + minutes));
  const until = Math.max(c.now, Math.max(c.now, ch.bonus_until ?? 0) + minutes * 60_000);
  await c.db.run("UPDATE children SET bonus_day = ?, bonus_minutes = ?, bonus_until = ?, policy_version = policy_version + 1 WHERE id = ?", day, total, until, childId);
  await wake(c, { child: childId }, "time");
  return total;
}

/** Gives extra time today ({ minutes }), or takes back extra time given today ({ minutes: -15 }). */
async function bonus(c: Ctx, who: Parent): Promise<Result> {
  const ch = await childOf(c, who, c.p[0]);
  const m = num(c.body.minutes);
  if (!m || Math.abs(m) < 1 || Math.abs(m) > 600) throw new HttpError(400, m && m < 0 ? "Take away between 1 and 600 minutes." : "Give between 1 and 600 minutes.");
  return [200, { ok: true, bonusMinutes: await giveBonus(c, ch.id, Math.round(m)) }];
}

async function usage(c: Ctx, who: Parent): Promise<Result> {
  const ch = await childOf(c, who, c.p[0]);
  const days = Math.max(1, Math.min(30, Number(c.q.get("days") ?? 7) || 7));
  const tz = await childTimezone(c, ch.id);
  const list: string[] = [];
  for (let i = days - 1; i >= 0; i--) list.push(localDay(tz, c.now - i * DAY));
  const rows = await c.db.all(
    `SELECT u.day, u.package, MAX(u.name) AS name, SUM(u.minutes) AS minutes, SUM(COALESCE(u.opens, 0)) AS opens
     FROM usage u JOIN devices d ON d.id = u.device_id WHERE d.child_id = ? AND u.day >= ? GROUP BY u.day, u.package`,
    ch.id, list[0]);
  return [200, {
    days: list.map((day) => {
      // Apps used for under a minute come in at 0, so their earlier figure is put right; they aren't listed.
      const apps = rows.filter((r) => r.day === day && r.minutes > 0).sort((a, b) => b.minutes - a.minutes)
        .map((r) => ({ package: r.package, name: r.name ?? r.package, minutes: r.minutes, opens: r.opens }));
      return { day, minutes: apps.reduce((s, a) => s + a.minutes, 0), apps };
    }),
  }];
}

async function childApps(c: Ctx, who: Parent): Promise<Result> {
  const ch = await childOf(c, who, c.p[0]);
  const policy = readPolicy(ch.policy);
  const day = localDay(await childTimezone(c, ch.id), c.now);
  const rows = await c.db.all(
    `SELECT a.package, MAX(a.name) AS name, MAX(a.category) AS category, MIN(a.first_seen) AS first_seen,
       (SELECT COALESCE(SUM(u.minutes), 0) FROM usage u JOIN devices d2 ON d2.id = u.device_id
          WHERE d2.child_id = ? AND u.day = ? AND u.package = a.package) AS today
     FROM apps a JOIN devices d ON d.id = a.device_id WHERE d.child_id = ? AND a.removed_at IS NULL GROUP BY a.package ORDER BY name COLLATE NOCASE`,
    ch.id, day, ch.id);
  const pending = await c.db.all("SELECT detail FROM requests WHERE child_id = ? AND kind = 'app' AND status = 'pending'", ch.id);
  const waiting = new Set(pending.map((r) => { try { return JSON.parse(r.detail).package } catch { return null } }));
  return [200, {
    apps: rows.map((r) => ({
      package: r.package, name: r.name, category: r.category, firstSeen: r.first_seen, todayMinutes: r.today,
      limit: policy.apps.limits[r.package] ?? null, blocked: policy.apps.blocked.includes(r.package),
      alwaysAllowed: policy.apps.alwaysAllowed.includes(r.package), waitingForApproval: waiting.has(r.package),
    })),
  }];
}

async function locations(c: Ctx, who: Parent): Promise<Result> {
  const ch = await childOf(c, who, c.p[0]);
  const hours = Math.max(1, Math.min(168, Number(c.q.get("hours") ?? 24) || 24));
  const rows = await c.db.all(
    `SELECT l.device_id, d.name AS device_name, l.at, l.lat, l.lon, l.accuracy FROM locations l
     JOIN devices d ON d.id = l.device_id WHERE d.child_id = ? AND l.at > ? ORDER BY l.at`, ch.id, c.now - hours * HOUR);
  return [200, { locations: rows.map((r) => ({ deviceId: r.device_id, deviceName: r.device_name, at: r.at, lat: r.lat, lon: r.lon, accuracy: r.accuracy })) }];
}

/**
 * The live map: where each child's phones last were, for a parent looking at it now. Looking keeps the phones
 * sending where they are every 15 seconds for the next minute (LIVE_FOR); the map asks again every 10 seconds
 * while it's open. Phones that weren't already sending are woken. With childId, only that child's phones.
 */
async function live(c: Ctx, who: Parent): Promise<Result> {
  const only = text(c.body.childId, 64) || null;
  if (only) await childOf(c, who, only);
  const children = await c.db.all(`SELECT * FROM children WHERE family_id = ? ${only ? "AND id = ?" : ""} ORDER BY created_at`,
    ...(only ? [who.familyId, only] : [who.familyId]));
  const out = [];
  for (const ch of children) {
    const policy = readPolicy(ch.policy);
    const devices = await c.db.all("SELECT * FROM devices WHERE child_id = ? ORDER BY created_at", ch.id);
    const phones = [], wakeUp = [];
    for (const d of devices) {
      const l = await c.db.first("SELECT at, lat, lon, accuracy FROM locations WHERE device_id = ? ORDER BY at DESC LIMIT 1", d.id);
      phones.push({ id: d.id, name: d.name, platform: d.platform, lastSeen: d.last_seen,
        location: l ? { lat: l.lat, lon: l.lon, accuracy: l.accuracy, at: l.at } : null });
      // Not sending yet, or gone quiet (asleep): wake it, at most every 30 seconds.
      const quiet = (d.live_until ?? 0) <= c.now || !l || l.at < c.now - 30_000;
      if (policy.location.enabled && quiet && (d.live_woke ?? 0) < c.now - 30_000) wakeUp.push(d);
    }
    if (policy.location.enabled && devices.length) {
      await c.db.run("UPDATE devices SET live_until = ? WHERE child_id = ?", c.now + LIVE_FOR, ch.id);
      for (const d of wakeUp) await c.db.run("UPDATE devices SET live_woke = ? WHERE id = ?", c.now, d.id);
      if (wakeUp.length) await wake(c, { rows: wakeUp }, "live");
    }
    out.push({ ...childJson(ch), sharing: !!policy.location.enabled, places: policy.location.places, devices: phones });
  }
  return [200, { now: c.now, liveFor: LIVE_FOR, children: out }];
}

// ---- linking a phone -------------------------------------------------------------------------------

async function newLink(c: Ctx, who: Parent): Promise<Result> {
  const ch = await childOf(c, who, c.p[0]);
  let code = "";
  for (let i = 0; i < 20 && !code; i++) {
    const tryCode = randomDigits(6);
    const taken = await c.db.first("SELECT 1 FROM links WHERE code = ? AND expires_at > ? AND status IN ('waiting', 'claimed')", tryCode, c.now);
    if (!taken) code = tryCode;
  }
  if (!code) throw new HttpError(503, "Couldn't make a code. Try again.");
  const id = randomId(), secret = randomToken("", 24);
  await c.db.run(
    "INSERT INTO links (id, family_id, child_id, code, secret_hash, status, created_at, expires_at) VALUES (?, ?, ?, ?, ?, 'waiting', ?, ?)",
    id, who.familyId, ch.id, code, await sha256(secret), c.now, c.now + LINK_TTL);
  const url = `rethink://link?server=${encodeURIComponent(c.origin)}&code=${code}&secret=${secret}`;
  return [201, { id, code, url, expiresAt: c.now + LINK_TTL, child: childJson(ch) }];
}

function linkJson(l: Row) {
  return {
    id: l.id, childId: l.child_id, status: l.status, code: l.code, expiresAt: l.expires_at,
    device: l.device_name ? { name: l.device_name, platform: l.platform, model: l.model, osVersion: l.os_version } : null,
  };
}

async function linkOf(c: Ctx, who: Parent): Promise<Row> {
  const l = await c.db.first("SELECT * FROM links WHERE id = ? AND family_id = ?", c.p[0], who.familyId);
  if (!l) throw new HttpError(404, "No such link.");
  return l;
}

async function getLink(c: Ctx, who: Parent): Promise<Result> {
  const l = await linkOf(c, who);
  const expired = l.expires_at < c.now && (l.status === "waiting" || l.status === "claimed");
  return [200, { link: { ...linkJson(l), status: expired ? "expired" : l.status } }];
}

/**
 * A code the parent reads out (or shows) so their child's phone can be unlinked on the phone itself. Without
 * one, a child can't unlink: the parent can always remove a phone from their own phone or computer.
 */
async function unlinkCode(c: Ctx, who: Parent): Promise<Result> {
  const ch = await childOf(c, who, c.p[0]);
  const code = randomDigits(6);
  const expiresAt = c.now + UNLINK_TTL;
  await c.db.run(
    `INSERT INTO unlink_codes (child_id, code_hash, expires_at) VALUES (?, ?, ?)
     ON CONFLICT(child_id) DO UPDATE SET code_hash = excluded.code_hash, expires_at = excluded.expires_at`,
    ch.id, await sha256(`${ch.id}:${code}`), expiresAt);
  return [200, { code, expiresAt }];
}

async function approveLink(c: Ctx, who: Parent): Promise<Result> {
  const l = await linkOf(c, who);
  if (l.status !== "claimed" || l.expires_at < c.now) throw new HttpError(409, "There's no phone waiting for approval. Make a new code.");
  const id = randomId(), token = randomToken("d_");
  const name = text(c.body.name, 60) || l.device_name || "Phone";
  await c.db.run(
    `INSERT INTO devices (id, family_id, child_id, token_hash, name, platform, model, os_version, created_at, last_seen)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    id, l.family_id, l.child_id, await sha256(token), name, l.platform, l.model, l.os_version, c.now, c.now);
  await c.db.run("UPDATE links SET status = 'approved', device_id = ?, device_token = ? WHERE id = ?", id, token, l.id);
  const d = await c.db.first("SELECT * FROM devices WHERE id = ?", id);
  return [200, { device: deviceJson(d!) }];
}

async function denyLink(c: Ctx, who: Parent): Promise<Result> {
  const l = await linkOf(c, who);
  await c.db.run("UPDATE links SET status = 'denied', device_token = NULL WHERE id = ?", l.id);
  return ok;
}

async function claimLink(c: Ctx): Promise<Result> {
  const key = "link:" + c.ip;
  await guard(c, "Too many wrong codes. Wait 10 minutes and try again.", { key, captchaAfter: 3, max: 10, window: 10 * MIN });
  const secret = text(c.body.secret, 100);
  const code = text(c.body.code, 10).replace(/\D/g, "");
  const l = secret
    ? await c.db.first("SELECT * FROM links WHERE secret_hash = ? AND status = 'waiting' AND expires_at > ?", await sha256(secret), c.now)
    : code.length === 6
      ? await c.db.first("SELECT * FROM links WHERE code = ? AND status = 'waiting' AND expires_at > ?", code, c.now)
      : null;
  if (!l) {
    await failed(c, key);
    throw new HttpError(404, "That code is wrong or has expired. Ask your parent for a new one.");
  }
  const claim = randomToken("c_");
  // "computer": ReThink for Computers, which checks a child's iPhone from its backups.
  const platform = c.body.platform === "ios" ? "ios" : c.body.platform === "computer" ? "computer" : "android";
  await c.db.run(
    `UPDATE links SET status = 'claimed', claim_hash = ?, device_name = ?, platform = ?, model = ?, os_version = ?, expires_at = ?
     WHERE id = ? AND status = 'waiting'`,
    await sha256(claim), text(c.body.deviceName, 60) || "Phone", platform, text(c.body.model, 60) || null,
    text(c.body.osVersion, 30) || null, c.now + APPROVE_TTL, l.id);
  const ch = await c.db.first("SELECT name FROM children WHERE id = ?", l.child_id);
  const fam = await c.db.first("SELECT name FROM families WHERE id = ?", l.family_id);
  const parents = await c.db.all("SELECT p.name FROM members m JOIN parents p ON p.id = m.parent_id WHERE m.family_id = ?", l.family_id);
  return [201, {
    claimId: l.id, claimToken: claim, expiresAt: c.now + APPROVE_TTL,
    child: { name: ch?.name }, family: { name: fam?.name }, parents: parents.map((p) => p.name),
  }];
}

async function claimStatus(c: Ctx): Promise<Result> {
  const l = await c.db.first("SELECT * FROM links WHERE id = ?", c.p[0]);
  if (!l || !l.claim_hash || !sameText(await sha256(bearer(c.req)), l.claim_hash)) throw new HttpError(404, "No such link.");
  if (l.status === "approved") {
    const token = l.device_token;
    if (!token) throw new HttpError(410, "This link has already been used.");
    await c.db.run("UPDATE links SET device_token = NULL WHERE id = ?", l.id);
    const ch = await c.db.first("SELECT * FROM children WHERE id = ?", l.child_id);
    const d = await c.db.first("SELECT * FROM devices WHERE id = ?", l.device_id);
    return [200, { status: "approved", deviceToken: token, device: d ? deviceJson(d) : null, child: ch ? childJson(ch) : null }];
  }
  if (l.status === "claimed" && l.expires_at < c.now) return [200, { status: "expired" }];
  return [200, { status: l.status === "claimed" ? "waiting" : l.status }];
}

// ---- phones (as seen by parents) -------------------------------------------------------------------

async function updateDevice(c: Ctx, who: Parent): Promise<Result> {
  const d = await deviceOf(c, who, c.p[0]);
  const name = text(c.body.name, 60) || d.name;
  let child = d.child_id;
  if (typeof c.body.childId === "string" && c.body.childId !== d.child_id) child = (await childOf(c, who, c.body.childId)).id;
  await c.db.run("UPDATE devices SET name = ?, child_id = ? WHERE id = ?", name, child, d.id);
  return ok;
}

async function deleteDevice(c: Ctx, who: Parent): Promise<Result> {
  const d = await deviceOf(c, who, c.p[0]);
  await c.db.run("DELETE FROM devices WHERE id = ?", d.id);
  await wake(c, { rows: [d] }, "unlinked"); // it checks in, is told it's no longer linked, and stops
  return ok;
}

async function lockDevice(c: Ctx, who: Parent): Promise<Result> {
  const d = await deviceOf(c, who, c.p[0]);
  await c.db.run("UPDATE devices SET locked = ? WHERE id = ?", c.body.locked === false ? 0 : 1, d.id);
  await wake(c, { device: d.id }, "lock");
  return ok;
}

async function commandDevice(c: Ctx, who: Parent): Promise<Result> {
  const d = await deviceOf(c, who, c.p[0]);
  const kind = text(c.body.kind, 20);
  if (!["ring", "locate", "refresh"].includes(kind)) throw new HttpError(400, "Unknown command.");
  await c.db.run("INSERT INTO commands (device_id, kind, created_at) VALUES (?, ?, ?)", d.id, kind, c.now);
  await wake(c, { device: d.id }, kind);
  return [201, { ok: true }];
}

// ---- alerts and requests (as seen by parents) ------------------------------------------------------

const ALERTS_SQL = `SELECT a.*, ch.name AS child_name, ch.photo AS child_photo, d.name AS device_name, d.platform,
    i.package IS NOT NULL AS has_icon FROM alerts a
  LEFT JOIN children ch ON ch.id = a.child_id LEFT JOIN devices d ON d.id = a.device_id
  LEFT JOIN app_icons i ON i.family_id = a.family_id AND i.package = a.app_package`;

async function alerts(c: Ctx, who: Parent): Promise<Result> {
  const after = Number(c.q.get("after") ?? 0) || 0;
  const limit = Math.max(1, Math.min(200, Number(c.q.get("limit") ?? 100) || 100));
  const child = c.q.get("childId");
  const rows = child
    ? await c.db.all(`${ALERTS_SQL} WHERE a.family_id = ? AND a.child_id = ? AND a.id > ? ORDER BY a.id DESC LIMIT ?`, who.familyId, child, after, limit)
    : await c.db.all(`${ALERTS_SQL} WHERE a.family_id = ? AND a.id > ? ORDER BY a.id DESC LIMIT ?`, who.familyId, after, limit);
  return [200, { alerts: rows.map(alertJson) }];
}

/** A parent opened an alert, saved it (or not), or said whether its advice helped. */
async function reviewAlert(c: Ctx, who: Parent): Promise<Result> {
  const id = Number(c.p[0]);
  const a = await c.db.first("SELECT id FROM alerts WHERE id = ? AND family_id = ?", id, who.familyId);
  if (!a) throw new HttpError(404, "No such alert.");
  const b = c.body ?? {};
  if (b.seen === true) await c.db.run("UPDATE alerts SET seen_at = COALESCE(seen_at, ?) WHERE id = ?", c.now, id);
  if (b.seen === false) await c.db.run("UPDATE alerts SET seen_at = NULL WHERE id = ?", id);
  if (typeof b.saved === "boolean") await c.db.run("UPDATE alerts SET saved = ? WHERE id = ?", b.saved ? 1 : 0, id);
  if (b.helpful === null || typeof b.helpful === "boolean") {
    await c.db.run("UPDATE alerts SET helpful = ? WHERE id = ?", b.helpful === null ? null : b.helpful ? 1 : 0, id);
  }
  const row = await c.db.first(`${ALERTS_SQL} WHERE a.id = ?`, id);
  return [200, { alert: alertJson(row) }];
}

/** Every alert (or one child's) marked as opened. */
async function readAllAlerts(c: Ctx, who: Parent): Promise<Result> {
  const child = typeof c.body?.childId === "string" ? c.body.childId : null;
  if (child) await c.db.run("UPDATE alerts SET seen_at = ? WHERE family_id = ? AND child_id = ? AND seen_at IS NULL", c.now, who.familyId, child);
  else await c.db.run("UPDATE alerts SET seen_at = ? WHERE family_id = ? AND seen_at IS NULL", c.now, who.familyId);
  return ok;
}

async function deleteAlert(c: Ctx, who: Parent): Promise<Result> {
  const r = await c.db.run("DELETE FROM alerts WHERE id = ? AND family_id = ?", Number(c.p[0]), who.familyId);
  if (!r.changes) throw new HttpError(404, "No such alert.");
  return ok;
}

const REQUESTS_SQL = "SELECT r.*, ch.name AS child_name FROM requests r LEFT JOIN children ch ON ch.id = r.child_id";

async function requests(c: Ctx, who: Parent): Promise<Result> {
  const all = c.q.get("status") === "all";
  const rows = await c.db.all(
    `${REQUESTS_SQL} WHERE r.family_id = ? ${all ? "" : "AND r.status = 'pending'"} ORDER BY r.id DESC LIMIT 200`, who.familyId);
  return [200, { requests: rows.map(requestJson) }];
}

async function decide(c: Ctx, who: Parent): Promise<Result> {
  const r = await c.db.first("SELECT * FROM requests WHERE id = ? AND family_id = ?", Number(c.p[0]), who.familyId);
  if (!r) throw new HttpError(404, "No such request.");
  if (r.status !== "pending") return ok;
  const approve = c.body.decision === "approve";
  const detail = JSON.parse(r.detail);
  const ch = await c.db.first("SELECT * FROM children WHERE id = ?", r.child_id);
  if (approve && ch) {
    const policy = readPolicy(ch.policy);
    if (r.kind === "time") {
      const m = num(c.body.minutes) ?? num(detail.minutes) ?? 15;
      await giveBonus(c, ch.id, Math.max(1, Math.min(600, Math.round(m))));
    } else if (r.kind === "app" && typeof detail.package === "string") {
      policy.apps.blocked = policy.apps.blocked.filter((p) => p !== detail.package);
      await c.db.run("UPDATE children SET policy = ?, policy_version = policy_version + 1 WHERE id = ?", JSON.stringify(policy), ch.id);
    } else if (r.kind === "profile") {
      if (typeof detail.name === "string" && detail.name.trim()) await c.db.run("UPDATE children SET name = ? WHERE id = ?", detail.name.trim().slice(0, 40), ch.id);
      if (typeof detail.photo === "string" || detail.removePhoto === true) {
        await c.db.run("UPDATE children SET photo = ? WHERE id = ?", typeof detail.photo === "string" ? detail.photo : null, ch.id);
        if (ch.photo !== detail.photo) await dropPhoto(c, ch.photo);
      }
    } else if (r.kind === "site" && typeof detail.host === "string") {
      const host = String(detail.host).toLowerCase();
      policy.web.blocked = policy.web.blocked.filter((h) => h !== host);
      if (!policy.web.allowed.includes(host)) policy.web.allowed.push(host);
      await c.db.run("UPDATE children SET policy = ?, policy_version = policy_version + 1 WHERE id = ?",
        JSON.stringify(mergePolicy(policy, policy)), ch.id);
    }
  } else if (!approve && r.kind === "profile") {
    await dropPhoto(c, detail.photo);
  } else if (!approve && ch && r.kind === "app" && typeof detail.package === "string") {
    const policy = readPolicy(ch.policy);
    if (!policy.apps.blocked.includes(detail.package)) policy.apps.blocked.push(detail.package);
    await c.db.run("UPDATE children SET policy = ?, policy_version = policy_version + 1 WHERE id = ?", JSON.stringify(policy), ch.id);
  }
  await c.db.run("UPDATE requests SET status = ?, decided_at = ?, decided_by = ? WHERE id = ?",
    approve ? "approved" : "denied", c.now, who.id, r.id);
  if (ch && r.kind !== "time") await wake(c, { child: ch.id }, "request"); // extra time already woke it
  return ok;
}

/** What's new since the parent last looked: for notifications on the parent's phone. */
async function feed(c: Ctx, who: Parent): Promise<Result> {
  const after = Number(c.q.get("after") ?? 0) || 0;
  await noticeQuietPhones(c, who.familyId);
  const a = await c.db.all(`${ALERTS_SQL} WHERE a.family_id = ? AND a.received_at > ? ORDER BY a.id DESC LIMIT 50`, who.familyId, after);
  const r = await c.db.all(`${REQUESTS_SQL} WHERE r.family_id = ? AND r.status = 'pending' AND r.created_at > ? ORDER BY r.id DESC LIMIT 50`, who.familyId, after);
  const l = await c.db.all("SELECT * FROM links WHERE family_id = ? AND status = 'claimed' AND expires_at > ?", who.familyId, c.now);
  return [200, { now: c.now, alerts: a.map(alertJson), requests: r.map(requestJson), links: l.map(linkJson) }];
}

// ---- what phones send ------------------------------------------------------------------------------

/** What the parent is told when a phone reports one of these going from on to off. */
const PROTECTIONS: Record<string, (device: string) => string> = {
  keyboard: (d) => `ReThink Keyboard was turned off on ${d}.`,
  // iPhone: iOS lets a child pick another keyboard from the globe key, and doesn't let ReThink switch back.
  keyboardInUse: (d) => `ReThink Keyboard hasn't been used on ${d} for a day. Another keyboard may be in use.`,
  fullAccess: (d) => `Full Access for ReThink Keyboard was turned off on ${d}.`,
  guard: (d) => `ReThink's message check was turned off on ${d}.`,
  usageAccess: (d) => `ReThink's screen time access was turned off on ${d}.`,
  deviceAdmin: (d) => `ReThink's uninstall protection was turned off on ${d}.`,
  location: (d) => `Location access for ReThink was turned off on ${d}.`,
  webFilter: (d) => `ReThink's website filter was turned off on ${d}.`,
  incoming: (d) => `ReThink's check of incoming messages was turned off on ${d}.`,
  photos: (d) => `ReThink's access to pictures was turned off on ${d}, so new photos can't be checked.`,
  // Android: things ReThink can't stop, only notice.
  autoTime: (d) => `Automatic date and time was turned off on ${d}. Changing the clock can get around time limits.`,
  noDebugging: (d) => `Developer options were turned on on ${d}. They can be used to get around ReThink.`,
};

async function checkin(c: Ctx, dev: Row): Promise<Result> {
  const status = typeof c.body.status === "object" && c.body.status ? c.body.status : {};
  let before: any = {};
  try { before = dev.status ? JSON.parse(dev.status) : {} } catch { /* ignore */ }
  for (const [k, msg] of Object.entries(PROTECTIONS)) {
    if (before?.protections?.[k] === true && status?.protections?.[k] === false) await addAlert(c, dev, "info", msg(dev.name), { reason: "protection" });
  }
  const tz = text(c.body.timezone, 60) || dev.timezone;
  await c.db.run("UPDATE devices SET status = ?, timezone = ?, app_version = ?, os_version = ? WHERE id = ?",
    JSON.stringify(status).slice(0, 4000), tz, text(c.body.appVersion, 20) || dev.app_version, text(c.body.osVersion, 30) || dev.os_version, dev.id);
  // Where to send a wake-up (Firebase's address for this copy of the app); an empty one means it has none now.
  if (typeof c.body.pushToken === "string" && c.body.pushToken.length <= 4096 && c.body.pushToken.trim() !== (dev.push_token ?? "")) {
    await c.db.run("UPDATE devices SET push_token = ? WHERE id = ?", c.body.pushToken.trim() || null, dev.id);
  }
  const ch = await c.db.first("SELECT * FROM children WHERE id = ?", dev.child_id);
  if (!ch) throw new HttpError(401, "This phone is no longer linked.");
  const day = localDay(tz, c.now);
  const commands = await c.db.all("SELECT id, kind, created_at FROM commands WHERE device_id = ? AND done_at IS NULL AND created_at > ?", dev.id, c.now - DAY);
  const pending = await c.db.all("SELECT detail FROM requests WHERE child_id = ? AND kind = 'app' AND status = 'pending'", ch.id);
  const fresh = await c.db.first("SELECT locked, live_until FROM devices WHERE id = ?", dev.id);
  const policy = readPolicy(ch.policy);
  const sendPolicy = Number(c.body.policyVersion) !== ch.policy_version;
  return [200, {
    serverTime: c.now,
    child: childJson(ch),
    device: { id: dev.id, name: dev.name },
    policyVersion: ch.policy_version,
    policy: sendPolicy ? policy : undefined,
    locked: !!fresh?.locked,
    // A parent has the live map open: send where the phone is every 15 seconds until this is false.
    live: !!policy.location.enabled && (fresh?.live_until ?? 0) > c.now,
    today: { day, bonusMinutes: ch.bonus_day === day ? ch.bonus_minutes : 0, bonusUntil: ch.bonus_until ?? 0, minutes: await minutesOn(c, ch.id, day) },
    pendingApps: pending.map((r) => { try { return JSON.parse(r.detail).package } catch { return null } }).filter(Boolean),
    commands: commands.map((x) => ({ id: x.id, kind: x.kind, createdAt: x.created_at })),
  }];
}

async function postAlert(c: Ctx, dev: Row): Promise<Result> {
  const a = c.body;
  if (!LEVELS.has(a.level) || typeof a.message !== "string" || !a.message.trim()) throw new HttpError(400, "level and message are required");
  await deviceLimit(c, dev, "alerts", 120);
  let kind = a.kind === undefined || a.kind === null ? "sent" : String(a.kind);
  if (!["sent", "incoming", "search", "photo"].includes(kind)) throw new HttpError(400, "Unknown kind of alert.");
  const ch = await c.db.first("SELECT policy, name FROM children WHERE id = ?", dev.child_id);
  // The child's own name on a message: it's one they wrote (see isChildsOwnName), with no one else named.
  let recipient: string | null = text(a.recipient, 100) || null;
  if ((kind === "sent" || kind === "incoming") && isChildsOwnName(recipient, ch?.name)) { kind = "sent"; recipient = null; }
  const policy = readPolicy(ch?.policy ?? null);
  if (a.level === "wellbeing" && !policy.keyboard.wellbeing) return [202, { ignored: true }];
  if (kind === "incoming" && !policy.keyboard.incoming) return [202, { ignored: true }];
  if (kind === "photo" && !policy.keyboard.photos) return [202, { ignored: true }];
  if (kind === "search" && !policy.web.searchAlerts) return [202, { ignored: true }];
  if (kind === "sent" && a.level !== "wellbeing" && a.level !== "info" && !policy.keyboard.alerts) return [202, { ignored: true }];
  // A search is what the alert is about, so it's always shown; messages follow "Include the Message".
  // A picture never leaves the phone: only that one may show nudity is kept.
  const message = kind === "photo" ? "A picture that may show nudity"
    : policy.keyboard.shareText || a.level === "info" || kind === "search" ? a.message.slice(0, 2000) : "(The message itself isn't shared.)";
  const score = num(a.score);
  const reason = text(a.reason, 100) || null;
  const r = await c.db.run(
    `INSERT OR IGNORE INTO alerts (family_id, child_id, device_id, client_id, level, score, reason, message, app_name, app_package,
       recipient, occurred_at, received_at, kind, category) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    dev.family_id, dev.child_id, dev.id, text(a.clientId ?? a.client_id, 64) || null, a.level,
    score !== null && score >= 0 && score <= 1 ? score : null, reason, message,
    text(a.appName ?? a.app_name, 100) || null, text(a.appPackage ?? a.app_package, 200) || null,
    recipient, Math.min(c.now, num(a.occurredAt) ?? c.now), c.now, kind === "sent" ? null : kind,
    categoryOf(a.level, kind, reason, a.category));
  if (r.changes && urgent(a.level)) await tellParents(c, dev.family_id);
  if (r.changes && (a.level === "alert" || a.level === "wellbeing")) {
    await mailParents(c, dev, { category: categoryOf(a.level, kind, reason, a.category), kind, appName: text(a.appName ?? a.app_name, 100) || null,
      recipient, at: Math.min(c.now, num(a.occurredAt) ?? c.now) });
  }
  return [201, { id: r.changes ? r.lastId : null, duplicate: !r.changes }];
}

/** The child pressed SOS: every parent is told at once, with where the phone is if it knows. */
async function postSos(c: Ctx, dev: Row): Promise<Result> {
  await deviceLimit(c, dev, "sos", 10);
  const lat = num(c.body.lat), lon = num(c.body.lon);
  const where = lat !== null && lon !== null && Math.abs(lat) <= 90 && Math.abs(lon) <= 180;
  const ch = await c.db.first("SELECT name FROM children WHERE id = ?", dev.child_id);
  const id = await addAlert(c, dev, "sos", `${ch?.name ?? "Your child"} pressed SOS on ${dev.name}.`,
    { kind: "sos", reason: "sos", lat: where ? lat : null, lon: where ? lon : null });
  await tellParents(c, dev.family_id);
  await mailParents(c, dev, { category: "sos", kind: "sos", appName: null, recipient: null, at: c.now });
  return [201, { id }];
}

/** Metres between two points. */
export function distance(lat1: number, lon1: number, lat2: number, lon2: number): number {
  const rad = Math.PI / 180, dLat = (lat2 - lat1) * rad, dLon = (lon2 - lon1) * rad;
  const s = Math.sin(dLat / 2) ** 2 + Math.cos(lat1 * rad) * Math.cos(lat2 * rad) * Math.sin(dLon / 2) ** 2;
  return 2 * 6_371_000 * Math.asin(Math.min(1, Math.sqrt(s)));
}

/** The parent's place a point is in, if any: the nearest whose circle it's inside. */
export function placeAt(places: Place[], lat: number, lon: number): Place | null {
  let best: Place | null = null, bestD = Infinity;
  for (const p of places) {
    const d = distance(lat, lon, p.lat, p.lon);
    if (d <= p.radius && d < bestD) { best = p; bestD = d; }
  }
  return best;
}

async function postUsage(c: Ctx, dev: Row): Promise<Result> {
  const day = text(c.body.day, 10);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(day) || !Array.isArray(c.body.apps)) throw new HttpError(400, "day and apps are required");
  await deviceLimit(c, dev, "usage", 120);
  for (const a of c.body.apps.slice(0, 300)) {
    const pkg = text(a?.package, 200), m = num(a?.minutes);
    if (!pkg || m === null) continue;
    await c.db.run(
      `INSERT INTO usage (device_id, day, package, name, minutes, opens) VALUES (?, ?, ?, ?, ?, ?)
       ON CONFLICT (device_id, day, package) DO UPDATE SET minutes = excluded.minutes, opens = excluded.opens, name = excluded.name`,
      dev.id, day, pkg, text(a.name, 100) || null, Math.max(0, Math.min(1440, Math.round(m))), num(a.opens));
  }
  return ok;
}

async function postApps(c: Ctx, dev: Row): Promise<Result> {
  if (!Array.isArray(c.body.apps)) throw new HttpError(400, "apps is required");
  await deviceLimit(c, dev, "apps", 30);
  // Every app this phone has had, even ones gone for now: Android stops listing an app for a moment while it
  // updates, and that mustn't make it a new app that needs a parent's OK again.
  const had = await c.db.all("SELECT package, removed_at FROM apps WHERE device_id = ?", dev.id);
  const known = new Set(had.map((r) => r.package));
  const present = new Set(had.filter((r) => r.removed_at == null).map((r) => r.package));
  const firstTime = known.size === 0;
  const ch = await c.db.first("SELECT policy FROM children WHERE id = ?", dev.child_id);
  const policy = readPolicy(ch?.policy ?? null);
  const seen = new Set<string>();
  for (const a of c.body.apps.slice(0, 1000)) {
    const pkg = text(a?.package, 200);
    if (!pkg || seen.has(pkg)) continue;
    seen.add(pkg);
    const name = text(a.name, 100) || pkg;
    await c.db.run(
      `INSERT INTO apps (device_id, package, name, category, first_seen) VALUES (?, ?, ?, ?, ?)
       ON CONFLICT (device_id, package) DO UPDATE SET name = excluded.name, category = excluded.category, removed_at = NULL`,
      dev.id, pkg, name, text(a.category, 40) || null, c.now);
    const icon = iconData(a.icon);
    if (icon) {
      await c.db.run(
        `INSERT INTO app_icons (family_id, package, data, updated_at) VALUES (?, ?, ?, ?)
         ON CONFLICT (family_id, package) DO UPDATE SET data = excluded.data, updated_at = excluded.updated_at`,
        dev.family_id, pkg, icon, c.now);
    }
    if (!firstTime && !known.has(pkg) && policy.apps.approveNew && !policy.apps.alwaysAllowed.includes(pkg)) {
      await c.db.run("INSERT INTO requests (family_id, child_id, device_id, kind, detail, status, created_at) VALUES (?, ?, ?, 'app', ?, 'pending', ?)",
        dev.family_id, dev.child_id, dev.id, JSON.stringify({ package: pkg, name }), c.now);
    }
  }
  for (const pkg of present) if (!seen.has(pkg)) await c.db.run("UPDATE apps SET removed_at = ? WHERE device_id = ? AND package = ?", c.now, dev.id, pkg);
  // Which apps the server has no icon for yet, so the phone sends just those next time.
  const icons = new Set((await c.db.all("SELECT package FROM app_icons WHERE family_id = ?", dev.family_id)).map((r) => r.package));
  return [200, { ok: true, needIcons: [...seen].filter((p) => !icons.has(p)) }];
}

const MAX_ICON = 12 * 1024; // bytes: the phone sends 96 px PNGs of 2 to 8 KB

/** An app's icon as sent: a small base64 PNG, or null if it isn't one. */
function iconData(v: unknown): string | null {
  if (typeof v !== "string" || !v || v.length > MAX_ICON * 1.4) return null;
  const b64 = v.replace(/^data:image\/png;base64,/, "").replace(/\s/g, "");
  if (!/^[A-Za-z0-9+/]+={0,2}$/.test(b64) || b64.length * 0.75 > MAX_ICON) return null;
  return b64.startsWith("iVBORw0KGgo") ? b64 : null; // a PNG's first bytes
}

/** An app's icon, for anyone in the family whose phone has the app. */
async function getIcon(c: Ctx, who: Parent): Promise<Result> {
  const r = await c.db.first("SELECT data FROM app_icons WHERE family_id = ? AND package = ?", who.familyId, decodeURIComponent(c.p[0]));
  if (!r) throw new HttpError(404, "No icon for that app.");
  const bytes = Uint8Array.from(atob(r.data), (ch) => ch.charCodeAt(0));
  return [200, new Response(bytes, { headers: {
    "Content-Type": "image/png", "Cache-Control": "private, max-age=86400", "X-Content-Type-Options": "nosniff",
  } })];
}

async function postLocation(c: Ctx, dev: Row): Promise<Result> {
  const lat = num(c.body.lat), lon = num(c.body.lon);
  if (lat === null || lon === null || Math.abs(lat) > 90 || Math.abs(lon) > 180) throw new HttpError(400, "lat and lon are required");
  await deviceLimit(c, dev, "location", 400); // every 15 seconds while a parent watches the live map
  const ch = await c.db.first("SELECT name, policy FROM children WHERE id = ?", dev.child_id);
  const policy = readPolicy(ch?.policy ?? null);
  if (!policy.location.enabled) return [202, { ignored: true }];
  const at = Math.min(c.now, num(c.body.at) ?? c.now);
  const accuracy = num(c.body.accuracy);
  const clear = (acc: number | null) => acc === null || acc <= 150;
  const prev = await c.db.first(
    "SELECT at, lat, lon FROM locations WHERE device_id = ? AND (accuracy IS NULL OR accuracy <= 150) ORDER BY at DESC LIMIT 1", dev.id);
  await c.db.run("INSERT OR REPLACE INTO locations (device_id, at, lat, lon, accuracy) VALUES (?, ?, ?, ?, ?)",
    dev.id, at, lat, lon, accuracy);
  // Arriving at or leaving a place the parent added. Only from clear fixes, in order, so a vague one doesn't flip it.
  if (policy.location.placeAlerts && policy.location.places.length && prev && prev.at < at && clear(accuracy)) {
    const was = placeAt(policy.location.places, prev.lat, prev.lon), now = placeAt(policy.location.places, lat, lon);
    const name = ch?.name ?? "Your child";
    if (was && was.id !== now?.id) await addAlert(c, dev, "info", `${name} left ${was.name}.`, { kind: "place", reason: "left", lat, lon, at });
    if (now && now.id !== was?.id) await addAlert(c, dev, "info", `${name} arrived at ${now.name}.`, { kind: "place", reason: "arrived", lat, lon, at });
  }
  // Whether a parent is still watching the live map, so the phone knows to keep sending or stop.
  return [200, { ok: true, live: (dev.live_until ?? 0) > c.now }];
}

async function postRequest(c: Ctx, dev: Row): Promise<Result> {
  const kind = text(c.body.kind, 10);
  if (!["time", "app", "site"].includes(kind)) throw new HttpError(400, "Unknown kind of request.");
  const ch = await c.db.first("SELECT policy FROM children WHERE id = ?", dev.child_id);
  if (!readPolicy(ch?.policy ?? null).phone.requests) throw new HttpError(403, "Your parent turned off requests.");
  if (await tooMany(c, "request:" + dev.id, 30, HOUR)) throw new HttpError(429, "That's a lot of requests. Wait a while before asking again.");
  await failed(c, "request:" + dev.id);
  const d = typeof c.body.detail === "object" && c.body.detail ? c.body.detail : {};
  const detail = kind === "time"
    ? { minutes: Math.max(5, Math.min(240, Math.round(num(d.minutes) ?? 15))), package: text(d.package, 200) || undefined, name: text(d.name, 100) || undefined }
    : kind === "app" ? { package: need(d.package, 200, "The app"), name: text(d.name, 100) || undefined }
    : { host: need(d.host, 253, "The website").toLowerCase() };
  const dup = await c.db.first("SELECT id FROM requests WHERE child_id = ? AND kind = ? AND detail = ? AND status = 'pending'", dev.child_id, kind, JSON.stringify(detail));
  if (dup) return [200, { id: dup.id, duplicate: true }];
  const r = await c.db.run("INSERT INTO requests (family_id, child_id, device_id, kind, detail, note, status, created_at) VALUES (?, ?, ?, ?, ?, ?, 'pending', ?)",
    dev.family_id, dev.child_id, dev.id, kind, JSON.stringify(detail), text(c.body.note, 200) || null, c.now);
  return [201, { id: r.lastId }];
}

async function myRequests(c: Ctx, dev: Row): Promise<Result> {
  const rows = await c.db.all("SELECT * FROM requests WHERE device_id = ? AND created_at > ? ORDER BY id DESC LIMIT 50", dev.id, c.now - DAY);
  return [200, { requests: rows.map(requestJson) }];
}

async function commandDone(c: Ctx, dev: Row): Promise<Result> {
  await c.db.run("UPDATE commands SET done_at = ? WHERE id = ? AND device_id = ?", c.now, Number(c.p[0]), dev.id);
  return ok;
}

/** A child's phone unlinking itself: only with a code from the parent (see unlinkCode). Five wrong tries wait 10 minutes. */
async function unlinkSelf(c: Ctx, dev: Row): Promise<Result> {
  const code = text(c.body?.code, 20).replace(/\D/g, "");
  if (!code) throw new HttpError(403, "Ask your parent for an unlink code.");
  const key = `unlink:${dev.child_id}`;
  await guard(c, "Too many wrong codes. Wait 10 minutes, then ask your parent for a new one.", { key, captchaAfter: 2, max: 5, window: 10 * MIN });
  const row = await c.db.first("SELECT * FROM unlink_codes WHERE child_id = ?", dev.child_id);
  if (!row || row.code_hash !== await sha256(`${dev.child_id}:${code}`)) {
    await failed(c, key);
    throw new HttpError(403, "That code isn't right. Check it with your parent.");
  }
  if (row.expires_at < c.now) throw new HttpError(403, "That code has run out. Ask your parent for a new one.");
  await c.db.run("DELETE FROM unlink_codes WHERE child_id = ?", dev.child_id);
  await addAlert(c, dev, "info", `${dev.name} was unlinked with your unlink code.`, { reason: "unlinked" });
  await c.db.run("DELETE FROM devices WHERE id = ?", dev.id);
  return ok;
}

/**
 * A phone that has stopped checking in: switched off, offline, reset, in safe mode, or ReThink stopped.
 * The parent is told once (and again a day later if it's still quiet), when their app or website next looks.
 */
async function noticeQuietPhones(c: Ctx, familyId: string): Promise<void> {
  const quiet = await c.db.all("SELECT * FROM devices WHERE family_id = ? AND last_seen < ?", familyId, c.now - QUIET.android);
  for (const d of quiet) {
    const limit = d.platform === "ios" ? QUIET.ios : d.platform === "computer" ? QUIET.computer : QUIET.android;
    if (d.last_seen >= c.now - limit) continue;
    const key = `quiet:${d.id}:${d.last_seen}`;
    if (await c.db.first("SELECT 1 FROM attempts WHERE key = ?", key)) continue;
    await failed(c, key);
    const hours = Math.floor((c.now - d.last_seen) / HOUR);
    const gap = hours >= 48 ? `${Math.floor(hours / 24)} days` : `${hours} hours`;
    await addAlert(c, d, "info", d.platform === "computer"
      ? `${d.name} hasn't checked the iPhone for ${gap}. The computer may be off, or the iPhone hasn't been on the same Wi-Fi. ` +
        `If it's no longer used, remove it from ReThink.`
      : `${d.name} hasn't checked in for ${gap}. It may be switched off or offline, or ReThink may have been stopped, ` +
        `or the phone reset. If it's no longer used, remove it from ReThink.`, { reason: "quiet" });
  }
}

// ---- routing ---------------------------------------------------------------------------------------

const ID = "([0-9a-f]{18})";
// ---- emails to parents -----------------------------------------------------------------------------

/** What each kind of alert is called, as the apps and website call it. */
export const ALERT_NAMES: Record<string, string> = {
  bullying: "Bullying", mental_health: "Mental Health", eating: "Eating & Body Image", sexual: "Sexual Content",
  drugs: "Drugs & Alcohol", violence: "Violence", grooming: "Predators", nudity: "Nudity", sos: "SOS", places: "Places", notice: "Notice",
};
/** The most alert emails a parent gets in a day (an SOS always goes). */
export const MAIL_PER_DAY = 20;
const SITE = "https://rethink-family.pages.dev";
/** Where an email's "Open ReThink" goes: the dashboard (the site's main address is the landing page). */
const DASHBOARD = `${SITE}/dashboard`;
const esc = (t: string) => t.replace(/[&<>"]/g, (ch) => `&#${ch.charCodeAt(0)};`);

/** An email in ReThink's plain black and white: a heading, some lines, and a button to open ReThink. */
function mailHtml(heading: string, lines: string[], button: { label: string; href: string }, foot: string, extra = "", unsubscribe?: string): string {
  return `<!doctype html><html><body style="margin:0;padding:32px 16px;background:#f4f5f7;font-family:-apple-system,Roboto,Helvetica,Arial,sans-serif;color:#111">
<div style="max-width:480px;margin:0 auto;background:#fff;border-radius:24px;padding:32px">
<p style="margin:0 0 16px;font-size:22px;font-weight:600;line-height:1.3">${esc(heading)}</p>
${lines.map((l) => `<p style="margin:0 0 12px;font-size:16px;line-height:1.5">${esc(l)}</p>`).join("\n")}
${extra}
<p style="margin:24px 0"><a href="${esc(button.href)}" style="display:inline-block;background:#111;color:#fff;text-decoration:none;font-weight:600;padding:14px 22px;border-radius:999px">${esc(button.label)}</a></p>
<p style="margin:0;font-size:13px;line-height:1.5;color:#5e6573">${esc(foot)}${unsubscribe ? ` <a href="${esc(unsubscribe)}" style="color:#5e6573">Unsubscribe</a>` : ""}</p>
</div></body></html>`;
}

// ---- unsubscribing from ReThink's emails, without signing in --------------------------------------------

/** The Unsubscribe link for one of a parent's emails ("alerts" or "weekly"), making their secret for it the first time. */
async function unsubscribeLink(db: Db, parentId: string, what: "alerts" | "weekly"): Promise<string> {
  let key = (await db.first("SELECT mail_key FROM parents WHERE id = ?", parentId))?.mail_key as string | null;
  if (!key) {
    await db.run("UPDATE parents SET mail_key = ? WHERE id = ? AND mail_key IS NULL", randomToken("", 24), parentId);
    key = (await db.first("SELECT mail_key FROM parents WHERE id = ?", parentId))?.mail_key;
  }
  return `${SITE}/v1/mail/unsubscribe?p=${parentId}&w=${what}&k=${encodeURIComponent(key ?? "")}`;
}

/** What mail apps read to show their own Unsubscribe button, which unsubscribes in one tap (RFC 8058). */
const unsubscribeHeaders = (link: string) => ({ "List-Unsubscribe": `<${link}>`, "List-Unsubscribe-Post": "List-Unsubscribe=One-Click" });

/**
 * The Unsubscribe link: shows a button (a mail app's link checker opening it changes nothing), and turns that email
 * off when it's pressed, or when a mail app's own Unsubscribe button sends its one-tap request.
 */
async function unsubscribe(c: Ctx): Promise<Result> {
  const id = c.q.get("p") ?? "", key = c.q.get("k") ?? "", alerts = c.q.get("w") === "alerts";
  const row = /^[0-9a-f]{18}$/.test(id) && key.length >= 20 ? await c.db.first("SELECT mail_key FROM parents WHERE id = ?", id) : null;
  const what = alerts ? "alert emails" : "the weekly email";
  if (!row?.mail_key || !sameText(row.mail_key, key)) {
    return [404, mailPage("This link doesn't work", "It may be from an old email. You can turn ReThink's emails off in Settings.", undefined, 404)];
  }
  if (c.req.method === "POST") {
    await c.db.run(`UPDATE parents SET ${alerts ? "email_alerts" : "weekly_email"} = 0 WHERE id = ?`, id);
    return [200, mailPage("You're Unsubscribed", `You won't get ${what} from ReThink any more. You can turn ${alerts ? "them" : "it"} back on in ReThink's Settings.`)];
  }
  return [200, mailPage(`Stop ${alerts ? "Alert Emails" : "the Weekly Email"}?`, `ReThink will stop sending you ${what}. Alerts still show in ReThink.`, "Unsubscribe")];
}

/** A small page in ReThink's look, for the Unsubscribe link: a heading, a line, and a button that sends the form. */
function mailPage(heading: string, line: string, button?: string, status = 200): Response {
  const html = `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>${esc(heading)} · ReThink</title></head>
<body style="margin:0;padding:48px 16px;background:#f4f5f7;font-family:-apple-system,Roboto,Helvetica,Arial,sans-serif;color:#111">
<div style="max-width:420px;margin:0 auto;background:#fff;border-radius:24px;padding:32px">
<p style="margin:0 0 12px;font-size:24px;font-weight:600;line-height:1.3">${esc(heading)}</p>
<p style="margin:0 0 24px;font-size:16px;line-height:1.5;color:#333">${esc(line)}</p>
${button ? `<form method="post"><button style="font:inherit;font-weight:600;background:#111;color:#fff;border:0;padding:14px 22px;border-radius:999px;cursor:pointer">${esc(button)}</button></form>` : ""}
</div></body></html>`;
  return new Response(html, { status, headers: {
    "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store", "Referrer-Policy": "no-referrer",
    "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'",
  } });
}

/** A time as the child's phone shows it, e.g. "3:11 PM". */
function clock(tz: string | null | undefined, at: number): string {
  try { return new Date(at).toLocaleTimeString("en-US", { timeZone: tz || "UTC", hour: "numeric", minute: "2-digit" }); } catch { return new Date(at).toISOString().slice(11, 16); }
}

/**
 * Emails each parent in the family who turned on alert emails, about an alert that just came: its type, the child,
 * the app and who it was to, and when. Never the message itself: that stays in ReThink.
 */
async function mailParents(c: Ctx, dev: Row, a: { category: string; kind: string; appName: string | null; recipient: string | null; at: number }) {
  const mail = c.mail;
  if (!mail) return;
  const parents = await c.db.all(
    `SELECT p.id, p.email, p.name, p.mail_day, p.mail_count FROM parents p JOIN members m ON m.parent_id = p.id
     WHERE m.family_id = ? AND p.email_alerts = 1`, dev.family_id);
  if (!parents.length) return;
  const ch = await c.db.first("SELECT name FROM children WHERE id = ?", dev.child_id);
  const child = ch?.name ?? "Your child";
  const type = ALERT_NAMES[a.category] ?? "Alert";
  const sos = a.category === "sos";
  const where = [a.recipient ? (a.kind === "incoming" ? `from ${a.recipient}` : `to ${a.recipient}`) : null, a.appName ? `in ${a.appName}` : null].filter(Boolean).join(" ");
  const what = sos ? `${child} pressed SOS on ${dev.name}.`
    : a.kind === "search" ? `${child} searched for something about ${type.toLowerCase()}${a.appName ? ` in ${a.appName}` : ""}.`
    : a.kind === "incoming" ? `${child} got a message that may be about ${type.toLowerCase()}${where ? " " + where : ""}.`
    : a.kind === "photo" ? `A picture on ${child}'s phone may show nudity.`
    : `${child} sent a message that may be about ${type.toLowerCase()}${where ? " " + where : ""}.`;
  const when = `${clock(dev.timezone, a.at)} on ${child}'s phone.`;
  const subject = sos ? `SOS from ${child}` : `${type} alert for ${child}`;
  const day = new Date(c.now).toISOString().slice(0, 10);
  for (const p of parents) {
    const today = p.mail_day === day ? p.mail_count : 0;
    if (!sos && today >= MAIL_PER_DAY) continue;
    await c.db.run("UPDATE parents SET mail_day = ?, mail_count = ? WHERE id = ?", day, today + 1, p.id);
    const foot = "You get these because Email Me Each Alert is on in ReThink's Settings. The message itself is only in ReThink.";
    const off = await unsubscribeLink(c.db, p.id, "alerts");
    c.later(mail.send(p.email, subject,
      `${what}\n${when}\n\n${sos ? "If you think they're in danger, call 112 or 999 now.\n\n" : ""}Open ReThink to see it and what you can do: ${DASHBOARD}\n\n${foot}\nUnsubscribe: ${off}`,
      mailHtml(subject, [what, when, ...(sos ? ["If you think they're in danger, call 112 or 999 now."] : [])], { label: "Open ReThink", href: DASHBOARD }, foot, "", off),
      unsubscribeHeaders(off)));
  }
}

/**
 * Sunday's email for each parent who turned it on: each child's week, with their screen time against the week before,
 * the apps they used most, the alerts by type and how many websites they opened. Run daily by the Worker (wrangler.toml);
 * it sends only on Sundays, and only once a week.
 */
export async function weeklyEmails(db: Db, mail: Mailer | undefined, now = Date.now()): Promise<number> {
  if (!mail || new Date(now).getUTCDay() !== 0) return 0;
  const parents = await db.all(
    `SELECT p.id, p.email, p.name, m.family_id FROM parents p JOIN members m ON m.parent_id = p.id
     WHERE p.weekly_email = 1 AND (p.weekly_sent_at IS NULL OR p.weekly_sent_at < ?)`, now - 6 * DAY);
  let sent = 0;
  for (const p of parents) {
    const kids = await db.all("SELECT id, name FROM children WHERE family_id = ? ORDER BY created_at", p.family_id);
    if (!kids.length) continue;
    const lines: string[] = [], blocks: string[] = [];
    for (const k of kids) {
      const days = (from: number, to: number) => [new Date(now - from * DAY).toISOString().slice(0, 10), new Date(now - to * DAY).toISOString().slice(0, 10)];
      const [a1, b1] = days(7, 1), [a0, b0] = days(14, 8);
      const sum = async (a: string, b: string) => (await db.first(
        "SELECT COALESCE(SUM(u.minutes), 0) AS m FROM usage u JOIN devices d ON d.id = u.device_id WHERE d.child_id = ? AND u.day BETWEEN ? AND ?", k.id, a, b))?.m ?? 0;
      const week = await sum(a1, b1), before = await sum(a0, b0);
      const top = await db.all(
        `SELECT COALESCE(MAX(u.name), u.package) AS name, SUM(u.minutes) AS m FROM usage u JOIN devices d ON d.id = u.device_id
         WHERE d.child_id = ? AND u.day BETWEEN ? AND ? GROUP BY u.package ORDER BY m DESC LIMIT 3`, k.id, a1, b1);
      const alerts = await db.all(
        "SELECT category, COUNT(*) AS n FROM alerts WHERE child_id = ? AND level != 'info' AND received_at >= ? GROUP BY category ORDER BY n DESC", k.id, now - 7 * DAY);
      const sites = (await db.first("SELECT COUNT(DISTINCT title) AS n FROM activity WHERE child_id = ? AND kind = 'site' AND at >= ?", k.id, now - 7 * DAY))?.n ?? 0;
      const hm = (m: number) => (m >= 60 ? `${Math.floor(m / 60)} hr ${m % 60 ? (m % 60) + " min" : ""}`.trim() : `${m} min`);
      const change = before ? Math.round(((week - before) / before) * 100) : null;
      const time = `Screen time: ${hm(week)} this week, about ${hm(Math.round(week / 7))} a day` +
        (change === null ? "." : change === 0 ? ", the same as the week before." : `, ${Math.abs(change)}% ${change > 0 ? "more" : "less"} than the week before.`);
      const apps = top.length ? `Most used: ${top.map((t) => `${t.name} (${hm(t.m)})`).join(", ")}.` : "";
      const total = alerts.reduce((n, a) => n + a.n, 0);
      const al = total ? `Alerts: ${total} — ${alerts.map((a) => `${ALERT_NAMES[a.category] ?? "Other"} ${a.n}`).join(", ")}.` : "Alerts: none this week.";
      const web = sites ? `Websites: ${sites} opened.` : "";
      const said = [time, apps, al, web].filter(Boolean);
      lines.push(k.name, ...said, "");
      blocks.push(`<p style="margin:20px 0 8px;font-size:17px;font-weight:600">${esc(k.name)}</p>` +
        said.map((l) => `<p style="margin:0 0 6px;font-size:15px;line-height:1.5;color:#333">${esc(l)}</p>`).join(""));
    }
    const first = String(p.name).split(/\s+/)[0];
    const foot = "You get this because Weekly Email is on in ReThink's Settings.";
    const off = await unsubscribeLink(db, p.id, "weekly");
    const ok = await mail.send(p.email, "Your family's week in ReThink",
      `Hi ${first},\n\nHere's how the week went.\n\n${lines.join("\n")}\nSee more in ReThink: ${DASHBOARD}\n\n${foot}\nUnsubscribe: ${off}`,
      mailHtml(`Hi ${first}, here's your family's week`, [], { label: "Open ReThink", href: DASHBOARD }, foot, blocks.join("\n"), off),
      unsubscribeHeaders(off));
    if (ok) { await db.run("UPDATE parents SET weekly_sent_at = ? WHERE id = ?", now, p.id); sent++; }
  }
  return sent;
}

// ---- what the child's phone did: websites, videos, searches -----------------------------------------

const ACTIVITY_KINDS = new Set(["site", "video", "search"]);

/** A child's phone sending what it opened since it last sent: websites, YouTube videos and searches. */
async function postActivity(c: Ctx, dev: Row): Promise<Result> {
  if (!Array.isArray(c.body.items)) throw new HttpError(400, "items is required");
  await deviceLimit(c, dev, "activity", 60);
  const ch = await c.db.first("SELECT policy FROM children WHERE id = ?", dev.child_id);
  if (!readPolicy(ch?.policy ?? null).web.history) return [202, { ignored: true }];
  let added = 0;
  for (const it of c.body.items.slice(0, 100)) {
    const kind = String(it?.kind ?? ""), title = text(it?.title, 300);
    if (!ACTIVITY_KINDS.has(kind) || !title) continue;
    const r = await c.db.run(
      `INSERT OR IGNORE INTO activity (child_id, device_id, kind, at, title, detail, app_name, app_package, client_id)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      dev.child_id, dev.id, kind, Math.min(c.now, num(it.at) ?? c.now), title, text(it.detail, 300) || null,
      text(it.appName, 100) || null, text(it.appPackage, 200) || null, text(it.clientId, 64) || null);
    added += r.changes;
  }
  return [201, { added }];
}

const activityJson = (r: Row) => ({ id: r.id, kind: r.kind, at: r.at, title: r.title, detail: r.detail, appName: r.app_name, appPackage: r.app_package });

/** A child's history, newest first: websites, videos or searches (kind), before a time (for the next page). */
async function activity(c: Ctx, who: Parent): Promise<Result> {
  const ch = await childOf(c, who, c.p[0]);
  const kind = c.q.get("kind");
  const before = Number(c.q.get("before")) || c.now + 1;
  const rows = await c.db.all(
    `SELECT * FROM activity WHERE child_id = ? AND at < ? ${kind && ACTIVITY_KINDS.has(kind) ? "AND kind = ?" : ""} ORDER BY at DESC LIMIT 100`,
    ...(kind && ACTIVITY_KINDS.has(kind) ? [ch.id, before, kind] : [ch.id, before]));
  return [200, { items: rows.map(activityJson), more: rows.length === 100 }];
}

/**
 * A child's day, in order: where they were (stays at a place, from the phone's locations), alerts, websites, videos and
 * searches, and what they asked for. day is YYYY-MM-DD where the child is; today if not given.
 */
async function timeline(c: Ctx, who: Parent): Promise<Result> {
  const ch = await childOf(c, who, c.p[0]);
  const devs = await c.db.all("SELECT id, name, timezone FROM devices WHERE child_id = ?", ch.id);
  const tz = devs.find((d) => d.timezone)?.timezone ?? null;
  const asked = c.q.get("day");
  let from = dayStart(tz, c.now);
  if (asked && /^\d{4}-\d{2}-\d{2}$/.test(asked) && asked !== localDay(tz, c.now)) {
    const back = Math.round((Date.parse(localDay(tz, c.now)) - Date.parse(asked)) / DAY);
    if (back < 0 || back > 31) throw new HttpError(400, "That day isn't kept.");
    from = dayStart(tz, from - back * DAY + 12 * HOUR);
  }
  const to = dayStart(tz, from + 36 * HOUR);
  const items: Record<string, unknown>[] = [];
  const alerts = await c.db.all(
    "SELECT * FROM alerts WHERE child_id = ? AND COALESCE(occurred_at, received_at) >= ? AND COALESCE(occurred_at, received_at) < ? AND level != 'info'", ch.id, from, to);
  for (const a of alerts) items.push({ type: "alert", at: a.occurred_at ?? a.received_at, alert: alertJson(a) });
  const acts = await c.db.all("SELECT * FROM activity WHERE child_id = ? AND at >= ? AND at < ? ORDER BY at", ch.id, from, to);
  for (const a of acts) items.push({ type: a.kind, at: a.at, ...activityJson(a) });
  const reqs = await c.db.all("SELECT * FROM requests WHERE child_id = ? AND created_at >= ? AND created_at < ?", ch.id, from, to);
  for (const r of reqs) if (r.kind !== "profile") items.push({ type: "request", at: r.created_at, request: requestJson(r) });
  // Where they were: points close together make one stay, named by the parent's place it's in.
  const places = readPolicy(ch.policy).location.places;
  const pts = await c.db.all(
    `SELECT l.at, l.lat, l.lon FROM locations l JOIN devices d ON d.id = l.device_id WHERE d.child_id = ? AND l.at >= ? AND l.at < ? ORDER BY l.at`, ch.id, from, to);
  let stay: { start: number; end: number; lat: number; lon: number; n: number } | null = null;
  const flush = () => {
    if (!stay) return;
    const place = placeAt(places, stay.lat, stay.lon);
    items.push({ type: "place", at: stay.start, until: stay.end, lat: stay.lat, lon: stay.lon, place: place?.name ?? null });
  };
  for (const p of pts) {
    if (stay && distance(stay.lat, stay.lon, p.lat, p.lon) <= 150) { stay.end = p.at; continue; }
    flush();
    stay = { start: p.at, end: p.at, lat: p.lat, lon: p.lon, n: 1 };
  }
  flush();
  items.sort((a, b) => (a.at as number) - (b.at as number));
  return [200, { day: localDay(tz, from + HOUR), from, to, items }];
}

const ROUTES: Route[] = [
  ["GET", /^\/healthz$/, "none", async () => [200, { ok: true, version: VERSION }]],
  ["GET", /^\/v1\/mail\/unsubscribe$/, "none", unsubscribe],
  ["POST", /^\/v1\/mail\/unsubscribe$/, "none", unsubscribe],
  ["GET", /^\/v1\/auth\/options$/, "none", authOptions],
  ["GET", /^\/v1\/auth\/google\/start$/, "none", googleStart],
  ["GET", /^\/v1\/auth\/google\/callback$/, "none", googleCallback],
  ["POST", /^\/v1\/auth\/google\/finish$/, "none", googleFinish],
  ["POST", /^\/v1\/auth\/signup\/code$/, "none", signUpCode],
  ["POST", /^\/v1\/auth\/signup$/, "none", signUp],
  ["POST", /^\/v1\/auth\/signin$/, "none", signIn],
  ["POST", /^\/v1\/auth\/reset$/, "none", resetStart],
  ["POST", /^\/v1\/auth\/reset\/confirm$/, "none", resetFinish],
  ["POST", /^\/v1\/auth\/signout$/, "none", signOut],
  ["GET", /^\/v1\/me$/, "parent", me],
  ["PATCH", /^\/v1\/me$/, "parent", updateMe],
  ["POST", /^\/v1\/me\/password$/, "parent", changePassword],
  ["DELETE", /^\/v1\/me$/, "parent", deleteMe],
  ["GET", /^\/v1\/me\/export$/, "parent", exportData],
  ["PUT", /^\/v1\/me\/push$/, "parent", setMyPush],
  ["DELETE", /^\/v1\/me\/push$/, "parent", setMyPush],
  ["PUT", /^\/v1\/me\/photo$/, "parent", setMyPhoto],
  ["PUT", /^\/v1\/me\/passcode$/, "parent", setPasscode],
  ["POST", /^\/v1\/me\/passcode\/check$/, "parent", checkPasscode],
  ["DELETE", /^\/v1\/me\/photo$/, "parent", removeMyPhoto],
  ["GET", new RegExp(`^/v1/photos/${ID}$`), "either", getPhoto],
  ["GET", /^\/v1\/family$/, "parent", family],
  ["GET", /^\/v1\/family\/pulse$/, "parent", pulse],
  ["PATCH", /^\/v1\/family$/, "parent", renameFamily],
  ["POST", /^\/v1\/family\/invites$/, "parent", invite],
  ["POST", /^\/v1\/family\/join$/, "parent", join],
  ["DELETE", new RegExp(`^/v1/family/parents/${ID}$`), "parent", removeParent],
  ["POST", /^\/v1\/children$/, "parent", addChild],
  ["GET", new RegExp(`^/v1/children/${ID}$`), "parent", getChild],
  ["PATCH", new RegExp(`^/v1/children/${ID}$`), "parent", updateChild],
  ["DELETE", new RegExp(`^/v1/children/${ID}$`), "parent", deleteChild],
  ["PUT", new RegExp(`^/v1/children/${ID}/photo$`), "parent", setChildPhoto],
  ["DELETE", new RegExp(`^/v1/children/${ID}/photo$`), "parent", removeChildPhoto],
  ["GET", new RegExp(`^/v1/children/${ID}/policy$`), "parent", getPolicy],
  ["PUT", new RegExp(`^/v1/children/${ID}/policy$`), "parent", setPolicy],
  ["POST", new RegExp(`^/v1/children/${ID}/bonus$`), "parent", bonus],
  ["GET", new RegExp(`^/v1/children/${ID}/usage$`), "parent", usage],
  ["GET", new RegExp(`^/v1/children/${ID}/apps$`), "parent", childApps],
  ["GET", new RegExp(`^/v1/children/${ID}/locations$`), "parent", locations],
  ["GET", new RegExp(`^/v1/children/${ID}/activity$`), "parent", activity],
  ["GET", new RegExp(`^/v1/children/${ID}/timeline$`), "parent", timeline],
  ["POST", /^\/v1\/family\/live$/, "parent", live],
  ["POST", new RegExp(`^/v1/children/${ID}/links$`), "parent", newLink],
  ["POST", new RegExp(`^/v1/children/${ID}/unlink-code$`), "parent", unlinkCode],
  ["GET", new RegExp(`^/v1/links/${ID}$`), "parent", getLink],
  ["POST", new RegExp(`^/v1/links/${ID}/approve$`), "parent", approveLink],
  ["POST", new RegExp(`^/v1/links/${ID}/deny$`), "parent", denyLink],
  ["PATCH", new RegExp(`^/v1/devices/${ID}$`), "parent", updateDevice],
  ["DELETE", new RegExp(`^/v1/devices/${ID}$`), "parent", deleteDevice],
  ["POST", new RegExp(`^/v1/devices/${ID}/lock$`), "parent", lockDevice],
  ["POST", new RegExp(`^/v1/devices/${ID}/commands$`), "parent", commandDevice],
  ["GET", /^\/v1\/alerts$/, "parent", alerts],
  ["DELETE", /^\/v1\/alerts\/(\d+)$/, "parent", deleteAlert],
  ["PATCH", /^\/v1\/alerts\/(\d+)$/, "parent", reviewAlert],
  ["POST", /^\/v1\/alerts\/read$/, "parent", readAllAlerts],
  ["GET", /^\/v1\/icons\/([A-Za-z0-9._%-]{1,200})$/, "parent", getIcon],
  ["GET", /^\/v1\/requests$/, "parent", requests],
  ["POST", /^\/v1\/requests\/(\d+)$/, "parent", decide],
  ["GET", /^\/v1\/feed$/, "parent", feed],
  ["POST", /^\/v1\/link\/claim$/, "none", claimLink],
  ["GET", new RegExp(`^/v1/link/claim/${ID}$`), "none", claimStatus],
  ["POST", /^\/v1\/device\/checkin$/, "device", checkin],
  ["POST", /^\/v1\/device\/alerts$/, "device", postAlert],
  ["POST", /^\/v1\/device\/usage$/, "device", postUsage],
  ["POST", /^\/v1\/device\/apps$/, "device", postApps],
  ["POST", /^\/v1\/device\/location$/, "device", postLocation],
  ["POST", /^\/v1\/device\/activity$/, "device", postActivity],
  ["POST", /^\/v1\/device\/sos$/, "device", postSos],
  ["POST", /^\/v1\/device\/requests$/, "device", postRequest],
  ["GET", /^\/v1\/device\/requests$/, "device", myRequests],
  ["POST", /^\/v1\/device\/profile$/, "device", askProfile],
  ["POST", /^\/v1\/device\/commands\/(\d+)\/done$/, "device", commandDone],
  ["DELETE", /^\/v1\/device$/, "device", unlinkSelf],
  ["POST", /^\/v1\/device\/unlink$/, "device", unlinkSelf],
];

function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff" },
  });
}

/** Answers one API request, or returns null if the path isn't part of the API. */
export async function handle(req: Request, env: Env): Promise<Response | null> {
  const url = new URL(req.url);
  if (!url.pathname.startsWith("/v1/") && url.pathname !== "/healthz") return null;
  // Android's HTTP client can't send PATCH, so it sends POST saying it means PATCH.
  const method = req.method === "POST" && req.headers.get("X-HTTP-Method-Override") === "PATCH" ? "PATCH" : req.method;
  const route = ROUTES.find(([m, re]) => m === method && re.test(url.pathname));
  if (!route) {
    return ROUTES.some(([, re]) => re.test(url.pathname)) ? json(405, { error: "Method not allowed" }) : json(404, { error: "Not found" });
  }
  const [, re, auth, fn] = route;
  try {
    let body: any = {};
    if (method !== "GET") {
      if (Number(req.headers.get("Content-Length") ?? 0) > MAX_BODY) throw new HttpError(413, "Too large");
      const raw = await req.text();
      if (raw.length > MAX_BODY) throw new HttpError(413, "Too large");
      // An Unsubscribe button's form, or a mail app's one-tap request, isn't JSON, and needs nothing from its body.
      if (raw && !url.pathname.startsWith("/v1/mail/")) {
        try { body = JSON.parse(raw) } catch { throw new HttpError(400, "Invalid JSON") }
        if (typeof body !== "object" || body === null || Array.isArray(body)) throw new HttpError(400, "Expected a JSON object");
      }
    }
    const c: Ctx = {
      db: env.db, now: env.now ?? Date.now(), ip: ipKey(env.ip ?? "unknown"), origin: url.origin, req,
      p: url.pathname.match(re)!.slice(1), q: url.searchParams, body, captcha: env.captcha ?? turnstile(), mail: env.mail ?? null,
      push: env.push ?? null, google: env.google ?? null, pepper: env.pepper || null, later: env.later ?? ((p) => { p.catch((e) => console.error("after answering:", e)); }),
    };
    const who = auth === "parent" ? await parentFor(c) : auth === "device" ? await deviceFor(c)
      : auth === "either" ? (bearer(req).startsWith("s_") ? await parentFor(c) : await deviceFor(c)) : null;
    const [status, out] = await fn(c, who);
    return out instanceof Response ? out : json(status, out);
  } catch (e) {
    if (e instanceof HttpError) return json(e.status, { error: e.message, ...e.extra });
    console.error("internal error", e);
    return json(500, { error: "Something went wrong on the server." });
  }
}

/** Deletes what's past keeping: run daily. */
export async function purge(db: Db, now = Date.now()): Promise<void> {
  await db.run("DELETE FROM alerts WHERE received_at < ? OR occurred_at < ?", now - KEEP.alerts, now - KEEP.alerts);
  await db.run("DELETE FROM locations WHERE at < ?", now - KEEP.locations);
  await db.run("DELETE FROM activity WHERE at < ?", now - KEEP.activity);
  await db.run("DELETE FROM usage WHERE day < ?", new Date(now - KEEP.usage).toISOString().slice(0, 10));
  await db.run("DELETE FROM sessions WHERE last_used < ?", now - KEEP.sessions);
  await db.run("DELETE FROM requests WHERE status != 'pending' AND decided_at < ?", now - KEEP.requests);
  await db.run("DELETE FROM requests WHERE status = 'pending' AND created_at < ?", now - KEEP.requests);
  await db.run("UPDATE links SET device_token = NULL WHERE device_token IS NOT NULL AND expires_at < ?", now);
  await db.run("DELETE FROM links WHERE expires_at < ?", now - DAY);
  await db.run("DELETE FROM invites WHERE expires_at < ?", now);
  await db.run("DELETE FROM commands WHERE created_at < ?", now - DAY);
  await db.run("DELETE FROM attempts WHERE at < ?", now - DAY);
  await db.run("DELETE FROM unlink_codes WHERE expires_at < ?", now);
  await db.run("DELETE FROM reset_codes WHERE expires_at < ?", now);
  await db.run("DELETE FROM google_signins WHERE created_at < ?", now - HOUR);
  await db.run("DELETE FROM signup_codes WHERE expires_at < ?", now);
  await db.run(`DELETE FROM photos WHERE created_at < ? AND id NOT IN (SELECT photo FROM parents WHERE photo IS NOT NULL)
    AND id NOT IN (SELECT photo FROM children WHERE photo IS NOT NULL)`, now - KEEP.requests - DAY);
}
