# ReThink server

Parent accounts, linked phones, family rules, alerts and screen time. It also serves the parent
website (`public/`), which does everything the parent's iPhone app does, from any browser.

It runs on **Cloudflare Workers + D1** (free plan) in production, and on **Node 22.18+** on your
own computer for testing. The same code (`src/app.ts`) runs in both.

## Try it on your computer

```sh
cd server
node src/node.ts --db :memory:     # a throwaway database; leave out --db to keep data in data/rethink.db
node scripts/demo.ts               # in a second window: a made-up family to look around
```

Open http://127.0.0.1:8787 and sign in as `demo@example.com` with the password `demo-password`.
To try it from a phone on the same Wi-Fi, start it with `--host 0.0.0.0`: it prints the address to use.

```sh
npm test                           # the API tests
```

## Put it on Cloudflare (one time)

1. Make a free Cloudflare account yourself at dash.cloudflare.com. Don't add a payment method:
   everything here fits the free plan.
2. In `server/`, sign in: `npx wrangler login` (it opens Cloudflare in your browser).
3. `npm run db:create`, then copy the `database_id` it prints into `wrangler.toml`.
4. `npm run db:migrate` makes the tables.
5. `npm run deploy`. It prints the address, like `https://rethink.<your-name>.workers.dev`.
6. Put that address in the apps: `RTServerURL` in `ios/project.yml` (or type it under
   **Server Settings** on the app's first screen).

To update later, run `npm run deploy` again. New files in `migrations/` need `npm run db:migrate` first.

## How it keeps families' data safe

- Passwords: PBKDF2-SHA256, 100,000 rounds, salted. Sign-in tokens and phone tokens are stored only as
  SHA-256 hashes, so a copy of the database can't be used to sign in.
- Forgotten password: a recovery key shown once at sign-up (also hashed); it changes each time it's used.
- Linking a phone: a 6-digit code (or QR code) that works for 10 minutes, then a parent must approve
  the exact phone. Wrong codes are rate-limited, as are sign-ins, sign-ups and recovery.
  Rate limits count a whole IPv6 network (/64) as one address, so new addresses don't mean new tries.
- Signing in with an email that has no account answers the same, and takes as long, as a wrong password.
- A linked phone can send only so much an hour (alerts, screen time, apps, location), so a phone or a
  stolen phone token can't flood a family or use up the server's free allowance.
- Families only ever see their own children, phones and alerts (tested in `test/api.test.ts`).
- Old data is deleted every day: alerts after 30 days, locations after 7, screen time after 35,
  requests after 30, unused sign-ins after 90.
- The website only runs its own scripts (a strict Content Security Policy), can't be framed, and is
  HTTPS only. Text from the server is only ever shown as text.
- The apps only talk unencrypted (http) to a test server on the same computer or home network.
- A parent can choose not to receive the message text with alerts, and deleting an account deletes
  the family's data if no other parent is in it.

## The API

All under `/v1`, JSON in and out, `Authorization: Bearer <token>`.

| Who | What |
| --- | --- |
| Parents | `auth/signup`, `auth/signin`, `auth/recover`, `auth/signout`, `me`, `me/password` |
| | `family`, `family/invites`, `family/join`, `family/parents/:id` |
| | `children`, `children/:id`, `children/:id/policy`, `/bonus`, `/usage`, `/apps`, `/locations`, `/links` |
| | `links/:id`, `/approve`, `/deny`; `devices/:id`, `/lock`, `/commands` (ring, locate, refresh) |
| | `alerts`, `requests`, `requests/:id` (approve or deny), `feed` (for notifications) |
| Phones | `link/claim`, `link/claim/:id` (waits for approval) |
| | `device/checkin` (status in, rules out), `device/alerts`, `/usage`, `/apps`, `/location`, `/requests`, `/commands/:id/done`, `DELETE device` |

The rules a parent sets (`policy`) are in `src/policy.ts`: daily limits, downtime, school time,
app limits, blocked and always-allowed apps, approval for new apps, website filtering, keyboard
alerts and location.
