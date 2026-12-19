// Passwords, tokens and codes, with the Web Crypto API (the same in Cloudflare Workers and Node).
const enc = new TextEncoder();

function hex(bytes: Uint8Array): string {
  return Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
}

function b64url(bytes: Uint8Array): string {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export function randomToken(prefix = "", bytes = 32): string {
  const b = new Uint8Array(bytes);
  crypto.getRandomValues(b);
  return prefix + b64url(b);
}

export function randomId(): string {
  const b = new Uint8Array(9);
  crypto.getRandomValues(b);
  return hex(b);
}

/** n random digits (the bias of 2^32 mod 10 is far too small to matter). */
export function randomDigits(n: number): string {
  const b = new Uint32Array(n);
  crypto.getRandomValues(b);
  return Array.from(b, (x) => String(x % 10)).join("");
}

/** A recovery key people can write down: 4 groups of 4 letters and digits, no look-alikes. */
export function recoveryKey(): string {
  const alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  const b = new Uint8Array(16);
  crypto.getRandomValues(b);
  const chars = Array.from(b, (x) => alphabet[x % alphabet.length]).join("");
  return chars.match(/.{4}/g)!.join("-");
}

export async function sha256(s: string): Promise<string> {
  return hex(new Uint8Array(await crypto.subtle.digest("SHA-256", enc.encode(s))));
}

// Cloudflare Workers allow at most 100,000 PBKDF2 iterations.
const ITERATIONS = 100_000;

async function pbkdf2(password: string, salt: string, iterations: number): Promise<string> {
  const key = await crypto.subtle.importKey("raw", enc.encode(password), "PBKDF2", false, ["deriveBits"]);
  const bits = await crypto.subtle.deriveBits(
    { name: "PBKDF2", hash: "SHA-256", salt: enc.encode(salt), iterations }, key, 256);
  return hex(new Uint8Array(bits));
}

export async function hashPassword(password: string): Promise<string> {
  const salt = randomToken("", 16);
  return `pbkdf2$${ITERATIONS}$${salt}$${await pbkdf2(password, salt, ITERATIONS)}`;
}

export async function verifyPassword(password: string, stored: string): Promise<boolean> {
  const [kind, iter, salt, hash] = stored.split("$");
  if (kind !== "pbkdf2" || !salt || !hash) return false;
  return sameText(await pbkdf2(password, salt, Number(iter)), hash);
}

/** HMAC-SHA256 of [message] with [key], as hex. */
export async function hmac(key: string, message: string): Promise<string> {
  const k = await crypto.subtle.importKey("raw", enc.encode(key), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return hex(new Uint8Array(await crypto.subtle.sign("HMAC", k, enc.encode(message))));
}

/** Compares without stopping at the first difference. */
export function sameText(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}
