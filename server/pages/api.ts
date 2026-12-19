// Cloudflare Pages Functions: the API (/v1/... and /healthz) runs the same code as on Workers and Node.
// Everything else is the parent website in ../public, served by Pages itself.
import { googleSignIn, handle, purge, resend, turnstile } from "../src/app.ts";
import { d1Db } from "../src/db.ts";
import { fcm } from "../src/push.ts";
import type { D1Database } from "../src/db.ts";

type Context = {
  request: Request;
  env: { DB: D1Database; TURNSTILE_SITE_KEY?: string; TURNSTILE_SECRET?: string; RESEND_API_KEY?: string; MAIL_FROM?: string; FCM_SERVICE_ACCOUNT?: string;
    GOOGLE_CLIENT_ID?: string; GOOGLE_CLIENT_SECRET?: string };
  waitUntil(p: Promise<unknown>): void;
};

let checkedAt = 0;
// One per running copy, so Google's sign-in for sending pushes is reused rather than done every time.
let pusher: { key?: string; it?: ReturnType<typeof fcm> } = {};

export async function api({ request, env, waitUntil }: Context): Promise<Response> {
  const db = d1Db(env.DB);
  const captcha = turnstile(env.TURNSTILE_SITE_KEY, env.TURNSTILE_SECRET);
  const mail = resend(env.RESEND_API_KEY, env.MAIL_FROM); // reset codes by email, once these are set
  // Wakes children's Android phones the moment something changes for them, and parents' when there's an SOS or a
  // worrying alert, once Firebase's key is set.
  if (pusher.key !== env.FCM_SERVICE_ACCOUNT) pusher = { key: env.FCM_SERVICE_ACCOUNT, it: fcm(env.FCM_SERVICE_ACCOUNT) };
  const later = (p: Promise<unknown>) => waitUntil(p.catch((e) => console.error("after answering:", e)));
  const google = googleSignIn(env.GOOGLE_CLIENT_ID, env.GOOGLE_CLIENT_SECRET); // Sign in with Google, once its key is set
  const res = await handle(request, { db, captcha, mail, push: pusher.it, google, later, ip: request.headers.get("CF-Connecting-IP") ?? "unknown" });
  // Pages has no daily timer, so old data is cleared here too, once a day, after answering.
  if (Date.now() - checkedAt > 10 * 60_000) {
    checkedAt = Date.now();
    waitUntil(dailyPurge(env.DB).catch((e) => console.error("purge failed", e)));
  }
  return res ?? new Response("Not found", { status: 404 });
}

async function dailyPurge(raw: D1Database): Promise<void> {
  const db = d1Db(raw), now = Date.now();
  if (await db.first("SELECT 1 FROM attempts WHERE key = 'purge' AND at > ?", now - 86_400_000)) return;
  await db.run("INSERT INTO attempts (key, at) VALUES ('purge', ?)", now);
  await purge(db, now);
}
