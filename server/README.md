# ReThink server

Parent accounts, linked phones, family rules, alerts and screen time. It also serves the parent
website (`public/`), which does everything the parent's iPhone app does, from any browser.

It runs on **Cloudflare Workers + D1** (free plan) in production, and on **Node 22.18+** on your
own computer for testing. The same code (`src/app.ts`) runs in both.

## Try it on your computer

```sh
cd server
node src/node.ts --db :memory: --test-mail   # a throwaway database; leave out --db to keep data in data/rethink.db
node scripts/demo.ts               # in a second window: a made-up family to look around
```

Open http://127.0.0.1:8787 and sign in as `demo@example.com` with the password `demo-password`.
To try it from a phone on the same Wi-Fi, start it with `--host 0.0.0.0`: it prints the address to use.

```sh
npm test                           # the API tests
```

## On Cloudflare

ReThink runs at **https://rethink-family.pages.dev** (free plan, no payment method):

- **Cloudflare Pages** (`pages/wrangler.toml`, project `rethink-family`) serves the parent website and
  runs the API through Pages Functions (`pages/functions/`), with the same `src/app.ts`.
- **A Worker** (`wrangler.toml`, `rethink`) only runs the daily clean-up of old data. It has no public
  address, because a workers.dev address carries the account's own name.
- **D1** (`rethink`) is the database both use.

The apps have the address built in (`default_server` in Android's `strings.xml`, `RTServerURL` in
`ios/project.yml`); **Server Settings** on the first screen can still change it.

Setting it up again from nothing, in `server/`: `npx wrangler login`, `npm run db:create` (put the
`database_id` it prints in both `wrangler.toml` files), `npm run db:migrate`, then `npm run deploy`.

To update, run `npm run deploy` (the Worker, then the website and API). New files in `migrations/` need `npm run db:migrate` first.

**The "not a robot" check** (Cloudflare Turnstile) uses Cloudflare's test keys, which always pass, until real
ones are set. Make a free Turnstile widget in the Cloudflare dashboard (hostname `rethink-family.pages.dev`,
plus `localhost` for testing; mode Managed, or Invisible, which the privacy page's link to Cloudflare's Turnstile
Privacy Addendum allows), then give Pages its keys: `npx wrangler pages secret put TURNSTILE_SITE_KEY`
and `npx wrangler pages secret put TURNSTILE_SECRET` in `server/pages`. On this computer, set the same two
environment variables before `node src/node.ts`.

**Emails** (the code that shows a new account's email is the parent's, and the code for a forgotten password) go through [Resend](https://resend.com): its free plan sends
100 a day. Make an account, add and verify a domain you own (Resend shows the DNS records to add), make an
API key that can only send, then `npx wrangler pages secret put RESEND_API_KEY` and
`npx wrangler pages secret put MAIL_FROM` (like `ReThink <noreply@your-domain>`) in `server/pages`. Until
they're set, the website and apps say new accounts can't be made and passwords can't be reset yet. On this
computer, without them, the server shows each code in its own window instead of emailing it. With `--test-mail`
(for tests, and `scripts/demo.ts`), emails are kept instead, and this computer can read the newest one to an
address at `/test/mail?to=...`.

**Instant changes on Android phones** (rules, Lock, Make Sound, the live map) and **SOS and alerts on parents'
Android phones within seconds** use Firebase Cloud Messaging, which is free. Without it, a child's phone still
checks in every 30 seconds while it's in use and when its screen comes on, but a phone that's asleep can be slow;
and a parent's phone only checks for new alerts about every 15 minutes (the website shows them at once either way).
With it, an SOS, or any alert that shows in Alerts Today, sends every parent's phone in the family a high-priority
"check alerts now" (kept for an hour if the phone is offline), and the phone fetches `feed` and shows the
notification. A parent's phone gives its address with `PUT /v1/me/push` while its notifications are on; it's kept
with that sign-in, so signing out forgets it. iPhone parents don't get these yet (that needs Apple's push service,
APNs). To set it up: make a Firebase project at
[console.firebase.google.com](https://console.firebase.google.com) (Google Analytics off), add an Android app
with the package name `com.kindkeys.app`, download its `google-services.json` and put it in `android/app/`
(it isn't saved in git), then build the app again. For the server, in Project settings › Service accounts,
make a private key, and give Pages the whole JSON file: `npx wrangler pages secret put FCM_SERVICE_ACCOUNT`
in `server/pages` (paste it, then delete the file). On this computer, set the `FCM_SERVICE_ACCOUNT`
environment variable to the same JSON. The messages carry no personal data, only "check in now" or "check
alerts now". Without the key, the server on this computer prints each push it would have sent instead.

**The live map** draws [OpenFreeMap](https://openfreemap.org)'s maps (OpenStreetMap data; free, no account or
key) with MapLibre (`public/vendor/maplibre`, BSD licence, in `public/licenses/`). On iPhone it's Apple's
MapKit. While a parent has the map open, the website or app asks `POST /v1/family/live` every 10 seconds, which
keeps the children's phones sending where they are every 15 seconds; a minute after the parent stops looking,
they go back to their usual pace. The Android app shows the website's `map.html` and hands it the answers
itself, so that page never holds a sign-in.

## How it keeps families' data safe

- Passwords: PBKDF2-SHA256, 100,000 rounds, salted. Sign-in tokens and phone tokens are stored only as
  SHA-256 hashes, so a copy of the database can't be used to sign in.
- Forgotten password: a 6-digit code emailed to the parent (kept only as a hash), good for 15 minutes and
  five tries; using it signs out everywhere else. Asking for one answers the same whether or not the email
  has an account. There are no recovery keys.
- Linking a phone: a 6-digit code (or QR code) that works for 10 minutes, then a parent must approve
  the exact phone.
- Passwords and codes (sign-in, reset codes, sign-up, invite, link and unlink codes, a password asked again):
  more than 5 tries in a minute waits a minute; after a few wrong ones, each further try needs Cloudflare
  Turnstile's "not a robot" check; after many, only waiting helps. A right password clears its account's
  wrong tries. Rate limits count a whole IPv6 network (/64) as one address, so new addresses don't mean new tries.
- Signing in with an email that has no account answers the same, and takes as long, as a wrong password.
- A linked phone can send only so much an hour (alerts, screen time, apps, location), so a phone or a
  stolen phone token can't flood a family or use up the server's free allowance.
- Families only ever see their own children, phones and alerts (tested in `test/api.test.ts`).
- Old data is deleted every day (by the Worker's timer, and by the API itself on Pages): alerts after
  30 days, locations after 7, screen time after 35, requests after 30, unused sign-ins after 90, records
  of wrong tries after 1. Alerts a phone couldn't send within 30 days are dropped on the phone too.
- On Android, sign-in tokens and the passcode's hash are encrypted with a key in Android's keystore; on
  iPhone, the parent's sign-in and the passcode's hash are in the Keychain.
- The website only runs its own scripts (a strict Content Security Policy), can't be framed, and is
  HTTPS only. Text from the server is only ever shown as text.
- The apps only talk unencrypted (http) to a test server on the same computer or home network.
- A parent can choose not to receive the message text with alerts, and deleting an account deletes
  the family's data if no other parent is in it.

## The API

All under `/v1`, JSON in and out, `Authorization: Bearer <token>`.

| Who | What |
| --- | --- |
| Parents | `auth/signup`, `auth/signin`, `auth/reset`, `auth/reset/confirm`, `auth/signout`, `me`, `me/password`, `me/push` (this phone's push address) |
| | `family`, `family/invites`, `family/join`, `family/parents/:id` |
| | `children`, `children/:id`, `children/:id/policy`, `/bonus`, `/usage`, `/apps`, `/locations`, `/links` |
| | `links/:id`, `/approve`, `/deny`; `devices/:id`, `/lock`, `/commands` (ring, locate, refresh) |
| | `alerts`, `requests`, `requests/:id` (approve or deny), `feed` (for notifications) |
| Phones | `link/claim`, `link/claim/:id` (waits for approval) |
| | `device/checkin` (status in, rules out), `device/alerts`, `/usage`, `/apps`, `/location`, `/requests`, `/commands/:id/done`, `DELETE device` |

The rules a parent sets (`policy`) are in `src/policy.ts`: daily limits, downtime, school time,
app limits, blocked and always-allowed apps, approval for new apps, website filtering, keyboard
alerts and location.
