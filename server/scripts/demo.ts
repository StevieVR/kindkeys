// Fills a local ReThink server with a made-up family, to try the parent website and app.
//   node src/node.ts --db :memory: --test-mail   (in one window: --test-mail lets this read the new account's code)
//   node scripts/demo.ts                  (in another; or: node scripts/demo.ts http://127.0.0.1:8787)
// Then sign in on the website as demo@example.com with the password "demo-password".
// Only for a server on your own computer: it refuses any other address.
// With --pictures (for the website's and app stores' pictures): Maya's phone linked too, and nothing a front page
// shouldn't show (no SOS, no self-harm alerts or searches).

const pictures = process.argv.includes("--pictures");
const server = (process.argv.slice(2).find((a) => !a.startsWith("--")) ?? "http://127.0.0.1:8787").replace(/\/$/, "");
if (!/^http:\/\/(127\.0\.0\.1|localhost)(:\d+)?$/.test(server)) {
  console.error("demo.ts only fills a server on this computer, like http://127.0.0.1:8787");
  process.exit(1);
}

async function call(method: string, path: string, token: string | null, body?: unknown): Promise<any> {
  const res = await fetch(server + path, {
    method,
    headers: { "Content-Type": "application/json", ...(token ? { Authorization: "Bearer " + token } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(`${method} ${path}: ${res.status} ${data.error ?? ""}`);
  return data;
}

const tz = Intl.DateTimeFormat().resolvedOptions().timeZone;
const day = (ago: number) => new Date(Date.now() - ago * 86400000).toLocaleDateString("en-CA", { timeZone: tz });

const demo = { name: "Sam Rivera", email: "demo@example.com", password: "demo-password", acceptTerms: true };
await call("POST", "/v1/auth/signup/code", null, demo);
const { subject } = await call("GET", "/test/mail?to=" + demo.email, null);
const { token } = await call("POST", "/v1/auth/signup", null, { ...demo, code: subject.slice(0, 6) });
const { child: alex } = await call("POST", "/v1/children", token, { name: "Alex", birthYear: new Date().getFullYear() - 12 });
const { child: maya } = await call("POST", "/v1/children", token, { name: "Maya", birthYear: new Date().getFullYear() - 9 });

// Link Alex's phone the way the app does: a code, a claim, the parent's approval.
const link = await call("POST", `/v1/children/${alex.id}/links`, token);
const claim = await call("POST", "/v1/link/claim", null, { code: link.code, deviceName: "Alex's Pixel", platform: "android", model: "Pixel 8a", osVersion: "16" });
await call("POST", `/v1/links/${link.id}/approve`, token);
const { deviceToken } = await call("GET", `/v1/link/claim/${claim.claimId}`, claim.claimToken);

// Alex's rules: a school-night limit, downtime, approval for new apps, location on.
const { policy } = await call("GET", `/v1/children/${alex.id}/policy`, token);
policy.screenTime.enabled = true;
policy.screenTime.dailyMinutes = [180, 120, 120, 120, 120, 120, 180];
policy.screenTime.downtime.enabled = true;
policy.apps.approveNew = true;
policy.apps.limits = { "com.roblox.client": 60 };
policy.apps.alwaysAllowed = ["com.google.android.apps.messaging"];
policy.web.blocked = ["example-games.com"];
policy.location.enabled = true;
policy.location.places = [{ id: "home", name: "Home", lat: 51.50135, lon: -0.14189, radius: 150 }, { id: "school", name: "School", lat: 51.5079, lon: -0.1281, radius: 250 }];
policy.apps.categoryLimits = { game: 90 };
policy.keyboard.incoming = true;
await call("PUT", `/v1/children/${alex.id}/policy`, token, { policy });

const apps = [
  ["com.google.android.youtube", "YouTube", "video"], ["com.roblox.client", "Roblox", "game"], ["com.duolingo", "Duolingo", "education"],
  ["com.android.chrome", "Chrome", "productivity"], ["com.google.android.apps.messaging", "Messages", "social"],
  ["com.google.android.apps.maps", "Maps", "maps"], ["com.spotify.music", "Spotify", "audio"],
].map(([pkg, name, category]) => ({ package: pkg, name, category }));
await call("POST", "/v1/device/checkin", deviceToken, {
  timezone: tz, appVersion: "2.0.0", osVersion: "16",
  status: { protections: { keyboard: true, fullAccess: true, guard: true, usageAccess: true, deviceAdmin: true, location: true }, battery: 0.72, charging: false },
});
await call("POST", "/v1/device/apps", deviceToken, { apps });
await call("POST", "/v1/device/apps", deviceToken, { apps: [...apps, { package: "com.zhiliaoapp.musically", name: "TikTok", category: "social" }] });

const week = [95, 140, 72, 118, 160, 64, 88];
for (let i = 6; i >= 0; i--) {
  const total = week[i];
  await call("POST", "/v1/device/usage", deviceToken, {
    day: day(i),
    apps: [
      { package: "com.google.android.youtube", name: "YouTube", minutes: Math.round(total * 0.4), opens: 9 },
      { package: "com.roblox.client", name: "Roblox", minutes: Math.round(total * 0.3), opens: 4 },
      { package: "com.duolingo", name: "Duolingo", minutes: Math.round(total * 0.1), opens: 2 },
      { package: "com.google.android.apps.messaging", name: "Messages", minutes: total - Math.round(total * 0.4) - Math.round(total * 0.3) - Math.round(total * 0.1), opens: 20 },
    ],
  });
}

const now = Date.now();
await call("POST", "/v1/device/alerts", deviceToken, { clientId: "demo-1", level: "alert", score: 0.91, reason: "insult", message: "nobody likes you, just leave the group", appName: "Messages", occurredAt: now - 3600000 * 26 });
if (!pictures) await call("POST", "/v1/device/alerts", deviceToken, { clientId: "demo-2", level: "wellbeing", score: 0.84, reason: "self-worth", message: "i feel like such a burden to everyone", appName: "Messages", occurredAt: now - 3600000 * 3 });
await call("POST", "/v1/device/alerts", deviceToken, { clientId: "demo-3", level: "alert", score: 0.88, reason: "insult", message: "you're so stupid lol", appName: "Discord", occurredAt: now - 60000 * 40 });
await call("POST", "/v1/device/requests", deviceToken, { kind: "time", detail: { minutes: 30, package: "com.roblox.client", name: "Roblox" }, note: "finishing a game with Jordan" });
await call("POST", "/v1/device/requests", deviceToken, { kind: "site", detail: { host: "scratch.mit.edu" }, note: "for coding club" });
await call("POST", "/v1/device/alerts", deviceToken, { clientId: "demo-4", kind: "incoming", level: "alert", score: 0.9, reason: "insult", message: "ur such a loser nobody wants u here", appName: "WhatsApp", recipient: "Unknown number", occurredAt: now - 60000 * 90 });
if (!pictures) await call("POST", "/v1/device/alerts", deviceToken, { clientId: "demo-5", kind: "search", level: "wellbeing", score: 1, reason: "want to die", message: "why do i want to die", appName: "YouTube", occurredAt: now - 60000 * 70 });
// Walking from school to home: the parent is told when Alex leaves and arrives.
await call("POST", "/v1/device/location", deviceToken, { lat: 51.5079, lon: -0.1281, accuracy: 20, at: now - 60000 * 50 });
await call("POST", "/v1/device/location", deviceToken, { lat: 51.5040, lon: -0.1350, accuracy: 20, at: now - 60000 * 35 });
await call("POST", "/v1/device/location", deviceToken, { lat: 51.50135, lon: -0.14189, accuracy: 25, at: now - 60000 * 20 });
if (!pictures) await call("POST", "/v1/device/sos", deviceToken, { lat: 51.50135, lon: -0.14189, accuracy: 25 });

if (pictures) {
  // Maya's iPhone: linked, a little screen time each day, and at home.
  const link2 = await call("POST", `/v1/children/${maya.id}/links`, token);
  const claim2 = await call("POST", "/v1/link/claim", null, { code: link2.code, deviceName: "Maya's iPhone", platform: "ios", model: "iPhone 15", osVersion: "26.1" });
  await call("POST", `/v1/links/${link2.id}/approve`, token);
  const { deviceToken: mayaToken } = await call("GET", `/v1/link/claim/${claim2.claimId}`, claim2.claimToken);
  await call("POST", "/v1/device/checkin", mayaToken, {
    timezone: tz, appVersion: "2.0.0", osVersion: "26.1",
    status: { protections: { keyboard: true, fullAccess: true, location: true }, battery: 0.9, charging: true },
  });
  const mayaWeek = [48, 62, 35, 55, 40, 70, 52];
  for (let i = 6; i >= 0; i--) {
    const total = mayaWeek[i];
    await call("POST", "/v1/device/usage", mayaToken, {
      day: day(i),
      apps: [
        { package: "com.duolingo", name: "Duolingo", minutes: Math.round(total * 0.35), opens: 3 },
        { package: "com.google.android.youtube", name: "YouTube", minutes: total - Math.round(total * 0.35), opens: 5 },
      ],
    });
  }
  await call("POST", "/v1/device/location", mayaToken, { lat: 51.5025, lon: -0.1335, accuracy: 15, at: now - 60000 * 5 });
}

console.log("Demo family ready. Sign in at", server, "as demo@example.com (password: demo-password).");
