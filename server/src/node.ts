// Runs the ReThink server on this computer, for testing (production runs on Cloudflare: see README.md).
//   node src/node.ts                       only this computer can reach it (http://127.0.0.1:8787)
//   node src/node.ts --host 0.0.0.0        phones on the same Wi-Fi can too
//   node src/node.ts --port 9000 --db data/test.db   (--db :memory: keeps nothing)
//   node src/node.ts --log                 prints each request's method, path and status (never its query or body)
//   node src/node.ts --test-mail           for tests: emails are kept, not sent, and this computer can read the
//                                          newest one to an address at /test/mail?to=... (to type its code)
import { createServer } from "node:http";
import { DatabaseSync } from "node:sqlite";
import { existsSync, mkdirSync, readFileSync, statSync } from "node:fs";
import { networkInterfaces } from "node:os";
import { dirname, extname, join, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";
import { googleSignIn, handle, purge, resend, turnstile } from "./app.ts";
import { fcm } from "./push.ts";
import type { Pusher } from "./push.ts";
import type { Google, Mailer } from "./app.ts";
import { migrate, syncDb } from "./db.ts";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const arg = (name: string, d: string) => {
  const i = process.argv.indexOf("--" + name);
  return i > 0 && process.argv[i + 1] ? process.argv[i + 1] : d;
};
const host = arg("host", "127.0.0.1");
const port = Number(arg("port", process.env.PORT ?? "8787"));
const dbPath = arg("db", join(root, "data", "rethink.db"));
const logRequests = process.argv.includes("--log");
const testMail = process.argv.includes("--test-mail");

if (dbPath !== ":memory:") mkdirSync(dirname(resolve(dbPath)), { recursive: true });
const sqlite = new DatabaseSync(dbPath);
sqlite.exec("PRAGMA foreign_keys = ON");
migrate(sqlite, (name) => readFileSync(join(root, "migrations", name), "utf8"));
const db = syncDb(sqlite);
await purge(db);
// The "not a robot" check: Cloudflare's always-passing test keys unless real ones are given.
const captcha = turnstile(process.env.TURNSTILE_SITE_KEY, process.env.TURNSTILE_SECRET);
// Reset codes by email with Resend's keys; without them, the code is shown here instead (not who it's for).
const shown: Mailer = { async send(_to, subject) { console.log(`Email not sent (emails aren't set up on this computer): "${subject}"`); return true; } };
// For tests (--test-mail): the newest email to each address, kept for /test/mail instead of sent.
const kept = new Map<string, { subject: string; text: string }>();
const keep: Mailer = { async send(to, subject, text) { kept.set(to.toLowerCase(), { subject, text }); console.log(`Email kept for the tests: "${subject}"`); return true; } };
const mail = testMail ? keep : resend(process.env.RESEND_API_KEY, process.env.MAIL_FROM) ?? shown;
// Waking phones with Firebase, if its service account key (the JSON) is given. Without it, each push is shown here
// instead (what it says, never the phone's address), and phones check in by themselves as usual.
const pretend: Pusher = { async send(_token, data) { console.log(`Push not sent (Firebase isn't set up on this computer): ${JSON.stringify(data)}`); return "ok"; } };
const push = fcm(process.env.FCM_SERVICE_ACCOUNT) ?? pretend;
setInterval(() => purge(db).catch(console.error), 3600_000).unref();
// Passcodes carried over between a parent's phones are keyed with this secret: on a test computer, a made-up one.
const pepper = process.env.PASSCODE_PEPPER || "test-computer-only";
// Sign in with Google with its key; on a test computer (--pretend-google), a made-up Google that signs in one made-up
// account straight away, so the buttons can be tried without Google.
const pretendGoogle = process.argv.includes("--pretend-google");
const google: Google | undefined = googleSignIn(process.env.GOOGLE_CLIENT_ID, process.env.GOOGLE_CLIENT_SECRET) ?? (pretendGoogle ? {
  clientId: "pretend", authorize: "/__pretend-google",
  async exchange(code) { return code === "pretend" ? { sub: "pretend-google-1", email: "google.parent@example.com", emailVerified: true, name: "Gale" } : null; },
} : undefined);

const TYPES: Record<string, string> = {
  ".html": "text/html; charset=utf-8", ".js": "text/javascript; charset=utf-8", ".mjs": "text/javascript; charset=utf-8", ".css": "text/css; charset=utf-8",
  ".svg": "image/svg+xml", ".png": "image/png", ".ico": "image/x-icon", ".json": "application/json",
  ".ttf": "font/ttf", ".txt": "text/plain; charset=utf-8", ".webp": "image/webp", ".jpg": "image/jpeg",
};
// The same headers Cloudflare adds from public/_headers.
const PAGE_HEADERS = {
  "Content-Security-Policy": "default-src 'self'; script-src 'self' https://challenges.cloudflare.com; frame-src https://challenges.cloudflare.com; img-src 'self' data: blob: https://tiles.openfreemap.org; connect-src 'self' https://tiles.openfreemap.org; worker-src 'self'; style-src 'self' 'unsafe-inline'; object-src 'none'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'",
  "X-Content-Type-Options": "nosniff",
  "Referrer-Policy": "no-referrer",
  "Permissions-Policy": "camera=(), microphone=(), geolocation=(self), payment=(), usb=()",
  "Cross-Origin-Opener-Policy": "same-origin",
  "Cache-Control": "no-store",
};
// --public dist serves the release copy (scripts/release.ts), to check it.
const publicDir = resolve(arg("public", join(root, "public")));

const server = createServer(async (req, res) => {
  try {
    // Read no more than the API ever takes (64 KB, with room to spare), so a huge upload can't fill this computer's memory.
    const chunks: Buffer[] = [];
    let size = 0;
    for await (const chunk of req) {
      size += (chunk as Buffer).length;
      if (size > 256 * 1024) { res.writeHead(413, { "Content-Type": "application/json" }).end('{"error":"Too large"}'); req.destroy(); return; }
      chunks.push(chunk as Buffer);
    }
    const headers: Record<string, string> = {};
    if (req.headers.authorization) headers.authorization = req.headers.authorization;
    if (req.headers["content-type"]) headers["content-type"] = req.headers["content-type"];
    const override = req.headers["x-http-method-override"];
    if (typeof override === "string") headers["x-http-method-override"] = override;
    const method = req.method ?? "GET";
    // The newest email to an address, for tests that type its code: only with --test-mail, and only from this computer.
    if (testMail && method === "GET" && (req.url ?? "").startsWith("/test/mail?")
        && ["127.0.0.1", "::1", "::ffff:127.0.0.1"].includes(req.socket.remoteAddress ?? "")) {
      const email = kept.get((new URL(req.url!, "http://local").searchParams.get("to") ?? "").trim().toLowerCase());
      res.writeHead(email ? 200 : 404, { "Content-Type": "application/json" }).end(JSON.stringify(email ?? { error: "No email to that address" }));
      return;
    }
    const request = new Request(`http://${req.headers.host ?? `${host}:${port}`}${req.url ?? "/"}`, {
      method, headers, body: method === "GET" || method === "HEAD" ? undefined : Buffer.concat(chunks),
    });
    if (pretendGoogle && method === "GET" && (req.url ?? "").startsWith("/__pretend-google?")) {
      const q = new URL(req.url!, "http://local").searchParams;
      const back = new URL(q.get("redirect_uri") ?? "/");
      back.search = new URLSearchParams({ code: "pretend", state: q.get("state") ?? "" }).toString();
      res.writeHead(302, { Location: back.toString() }).end();
      return;
    }
    const out = await handle(request, { db, captcha, mail, push, google, pepper, ip: req.socket.remoteAddress ?? "unknown" });
    if (out) {
      if (logRequests) console.log(`${new Date().toISOString()} ${method} ${new URL(request.url).pathname} ${out.status}`);
      res.writeHead(out.status, Object.fromEntries(out.headers));
      res.end(Buffer.from(await out.arrayBuffer()));
      return;
    }
    // The parent website.
    let path: string;
    try { path = decodeURIComponent(new URL(request.url).pathname); } catch { res.writeHead(400).end(); return; }
    let file = resolve(publicDir, "." + (path.endsWith("/") ? path + "index.html" : path));
    // A page's address without .html (/dashboard for dashboard.html), as Cloudflare serves them.
    if (!extname(file) && existsSync(file + ".html")) file += ".html";
    if (!file.startsWith(publicDir + sep) || !existsSync(file) || !statSync(file).isFile()) file = join(publicDir, "index.html");
    // The font never changes, so browsers may keep it (as public/_headers says for Cloudflare).
    const cache = path.startsWith("/fonts/") ? { "Cache-Control": "public, max-age=31536000, immutable" }
      : path.startsWith("/vendor/") ? { "Cache-Control": "public, max-age=86400" } : {};
    res.writeHead(200, { "Content-Type": TYPES[extname(file)] ?? "application/octet-stream", ...PAGE_HEADERS, ...cache });
    res.end(readFileSync(file));
  } catch (e) {
    console.error(e);
    res.writeHead(500).end();
  }
});

server.listen(port, host, () => {
  console.log("ReThink server running (Ctrl+C to stop).");
  const addrs = host === "0.0.0.0"
    ? Object.values(networkInterfaces()).flat().filter((a) => a && a.family === "IPv4" && !a.internal).map((a) => a!.address)
    : [host];
  for (const a of addrs) console.log(`  Parent website and server address: http://${a}:${port}`);
});
