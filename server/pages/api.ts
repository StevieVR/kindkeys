// Cloudflare Pages Functions: the API (/v1/... and /healthz) runs the same code as on Workers and Node.
// Everything else is the parent website in ../public, served by Pages itself.
import { handle } from "../src/app.ts";
import { d1Db } from "../src/db.ts";
import type { D1Database } from "../src/db.ts";

type Context = { request: Request; env: { DB: D1Database } };

export async function api({ request, env }: Context): Promise<Response> {
  const res = await handle(request, { db: d1Db(env.DB), ip: request.headers.get("CF-Connecting-IP") ?? "unknown" });
  return res ?? new Response("Not found", { status: 404 });
}
