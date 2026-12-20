// GET /download/<platform>: ReThink for Computers' installer for that computer, as one file. It's kept as pieces of
// 20 MiB in /dl/ (Pages takes files of up to 25 MiB; scripts/downloads.ts makes them), sent here one after another.
import list from "../../downloads.json" with { type: "json" };

type Item = { name: string; size: number; sha256: string; pieces: { path: string; size: number }[] };
type Context = {
  request: Request;
  params: { platform?: string };
  env: { ASSETS: { fetch(req: Request | string): Promise<Response> } };
  waitUntil(p: Promise<unknown>): void;
};
// Cloudflare's own stream that says how long the whole file is (so the browser shows its progress).
declare const FixedLengthStream: { new (length: number): TransformStream<Uint8Array, Uint8Array> };

const FILES = (list as { files: Record<string, Item> }).files;

function headers(item: Item): Headers {
  return new Headers({
    "Content-Type": "application/octet-stream",
    "Content-Disposition": `attachment; filename="${item.name}"`,
    "Content-Length": String(item.size),
    "Cache-Control": "public, max-age=3600",
    "X-Content-Type-Options": "nosniff",
    "X-Robots-Tag": "noindex",
  });
}

export async function onRequestGet({ request, params, env, waitUntil }: Context): Promise<Response> {
  const item = Object.hasOwn(FILES, params.platform ?? "") ? FILES[params.platform!] : null;
  if (!item) return new Response("There's no download by that name.", { status: 404, headers: { "Content-Type": "text/plain; charset=utf-8" } });
  const { readable, writable } = new FixedLengthStream(item.size);
  // Each piece goes straight through, as it comes, so none is held here whole.
  waitUntil((async () => {
    for (const piece of item.pieces) {
      const res = await env.ASSETS.fetch(new URL(`/dl/${piece.path}`, request.url).toString());
      if (!res.ok || !res.body) throw new Error(`piece ${piece.path}: ${res.status}`);
      await res.body.pipeTo(writable, { preventClose: true });
    }
    await writable.close();
  })().catch(async (e) => {
    console.error("download:", e);
    await writable.abort(e).catch(() => {});
  }));
  return new Response(readable, { headers: headers(item) });
}

export async function onRequestHead({ params }: Context): Promise<Response> {
  const item = Object.hasOwn(FILES, params.platform ?? "") ? FILES[params.platform!] : null;
  return item ? new Response(null, { headers: headers(item) }) : new Response(null, { status: 404 });
}
