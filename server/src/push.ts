// Waking a child's Android phone the moment a parent changes something (a lock, Play Sound, new rules, the live
// map), and a parent's Android phone the moment there's an SOS or a worrying alert, with Firebase Cloud Messaging.
// The message only says "check in now" or "check alerts now": nothing about the child or the family is in it, and
// the phone then asks this server what changed, as it always does.

/**
 * How long Firebase keeps trying to deliver one (seconds; a minute unless said), and a name that makes a newer one
 * replace an older one still waiting, so a phone that was offline gets one, not a pile.
 */
export type PushOptions = { ttl?: number; collapse?: string };

/** Sends a wake-up to one phone. "gone" means the phone's push address no longer works and should be forgotten. */
export type Pusher = { send(token: string, data: Record<string, string>, options?: PushOptions): Promise<"ok" | "gone" | "failed"> };

type Account = { project_id: string; client_email: string; private_key: string; token_uri?: string };

const SCOPE = "https://www.googleapis.com/auth/firebase.messaging";

const b64url = (bytes: Uint8Array | string) => {
  const s = typeof bytes === "string" ? bytes : String.fromCharCode(...bytes);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
};

function pemToDer(pem: string): ArrayBuffer {
  const body = pem.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  const raw = atob(body);
  const out = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; i++) out[i] = raw.charCodeAt(i);
  return out.buffer;
}

/**
 * Firebase Cloud Messaging, from the Firebase project's service account key (the whole JSON file, as one secret).
 * Undefined when it isn't set: phones then only check in by themselves (every 30 seconds while in use).
 */
export function fcm(serviceAccount?: string, send: typeof fetch = fetch): Pusher | undefined {
  if (!serviceAccount) return undefined;
  let account: Account;
  try { account = JSON.parse(serviceAccount) } catch { console.error("FCM_SERVICE_ACCOUNT isn't valid JSON"); return undefined; }
  if (!account?.project_id || !account.client_email || !account.private_key) { console.error("FCM_SERVICE_ACCOUNT is missing fields"); return undefined; }
  const tokenUri = account.token_uri || "https://oauth2.googleapis.com/token";
  let key: Promise<CryptoKey> | null = null;
  let access: { token: string; until: number } | null = null;

  async function accessToken(): Promise<string> {
    if (access && Date.now() < access.until) return access.token;
    key ??= crypto.subtle.importKey("pkcs8", pemToDer(account.private_key), { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
    const now = Math.floor(Date.now() / 1000);
    const unsigned = b64url(JSON.stringify({ alg: "RS256", typ: "JWT" })) + "." +
      b64url(JSON.stringify({ iss: account.client_email, scope: SCOPE, aud: tokenUri, iat: now, exp: now + 3600 }));
    const sig = new Uint8Array(await crypto.subtle.sign("RSASSA-PKCS1-v1_5", await key, new TextEncoder().encode(unsigned)));
    const r = await send(tokenUri, {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion: unsigned + "." + b64url(sig) }).toString(),
    });
    if (!r.ok) throw new Error(`Google sign-in for push failed (${r.status})`);
    const j = await r.json() as { access_token: string; expires_in?: number };
    access = { token: j.access_token, until: Date.now() + Math.max(60, (j.expires_in ?? 3600) - 120) * 1000 };
    return access.token;
  }

  return {
    async send(token, data, options = {}) {
      const ttl = Math.max(0, Math.round(options.ttl ?? 60));
      try {
        const r = await send(`https://fcm.googleapis.com/v1/projects/${encodeURIComponent(account.project_id)}/messages:send`, {
          method: "POST",
          headers: { Authorization: "Bearer " + await accessToken(), "Content-Type": "application/json" },
          // High priority so a phone asleep in a pocket wakes for it.
          body: JSON.stringify({ message: { token, data, android: {
            priority: "HIGH", ttl: `${ttl}s`, ...(options.collapse ? { collapse_key: options.collapse } : {}),
          } } }),
        });
        if (r.ok) return "ok";
        const err = await r.text();
        if (r.status === 404 || /UNREGISTERED|registration-token-not-registered/i.test(err)) return "gone";
        if (r.status === 400 && /INVALID_ARGUMENT/.test(err) && /token/i.test(err)) return "gone";
        if (r.status === 401) access = null;
        console.error("push failed", r.status);
        return "failed";
      } catch (e) {
        console.error("push failed", e);
        return "failed";
      }
    },
  };
}
