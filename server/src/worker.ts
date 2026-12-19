// Cloudflare Workers entry point. The parent website in public/ is served by Cloudflare itself;
// anything else comes here.
import { googleSignIn, handle, purge, resend, turnstile, weeklyEmails } from "./app.ts";
import { d1Db } from "./db.ts";
import { fcm } from "./push.ts";
import type { D1Database } from "./db.ts";

interface Env {
  DB: D1Database;
  TURNSTILE_SITE_KEY?: string;
  TURNSTILE_SECRET?: string;
  RESEND_API_KEY?: string;
  MAIL_FROM?: string;
  FCM_SERVICE_ACCOUNT?: string;
  GOOGLE_CLIENT_ID?: string;
  GOOGLE_CLIENT_SECRET?: string;
  PASSCODE_PEPPER?: string;
  ASSETS: { fetch(req: Request): Promise<Response> };
}

// One per running copy, so Google's sign-in for sending pushes is reused rather than done every time.
let pusher: { key?: string; it?: ReturnType<typeof fcm> } = {};
function push(account?: string) {
  if (pusher.key !== account) pusher = { key: account, it: fcm(account) };
  return pusher.it;
}

export default {
  async fetch(req: Request, env: Env, ctx: { waitUntil(p: Promise<unknown>): void }): Promise<Response> {
    const res = await handle(req, {
      db: d1Db(env.DB), captcha: turnstile(env.TURNSTILE_SITE_KEY, env.TURNSTILE_SECRET),
      mail: resend(env.RESEND_API_KEY, env.MAIL_FROM), ip: req.headers.get("CF-Connecting-IP") ?? "unknown",
      push: push(env.FCM_SERVICE_ACCOUNT), google: googleSignIn(env.GOOGLE_CLIENT_ID, env.GOOGLE_CLIENT_SECRET), pepper: env.PASSCODE_PEPPER, later: (p) => ctx.waitUntil(p.catch((e) => console.error("after answering:", e))),
    });
    return res ?? env.ASSETS.fetch(req);
  },
  // Daily (see wrangler.toml): delete old alerts, locations and screen time; on Sundays, the weekly emails.
  async scheduled(_event: unknown, env: Env): Promise<void> {
    await purge(d1Db(env.DB));
    await weeklyEmails(d1Db(env.DB), resend(env.RESEND_API_KEY, env.MAIL_FROM));
  },
};
