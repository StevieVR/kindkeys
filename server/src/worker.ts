// Cloudflare Workers entry point. The parent website in public/ is served by Cloudflare itself;
// anything else comes here.
import { handle, purge } from "./app.ts";
import { d1Db } from "./db.ts";
import type { D1Database } from "./db.ts";

interface Env {
  DB: D1Database;
  ASSETS: { fetch(req: Request): Promise<Response> };
}

export default {
  async fetch(req: Request, env: Env): Promise<Response> {
    const res = await handle(req, { db: d1Db(env.DB), ip: req.headers.get("CF-Connecting-IP") ?? "unknown" });
    return res ?? env.ASSETS.fetch(req);
  },
  // Daily (see wrangler.toml): delete old alerts, locations and screen time.
  async scheduled(_event: unknown, env: Env): Promise<void> {
    await purge(d1Db(env.DB));
  },
};
