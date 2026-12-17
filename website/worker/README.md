# Assembly and delivery waitlist

The website is a Next.js static export. The Cloudflare Worker handles `/api/*` on the same origin. A direct link to `/?waitlist=open` opens the dialog. The same query works on `/zh-CN`, `/zh-TW`, and `/ja`.

The Worker accepts one submission per verified RxLab account. Turso stores the account ID, contact email, filename, private object key, byte count, and UTC signup time. The browser prepares a ZIP of the project manifest, circuit, assembly instructions, firmware and referenced USDZ models. It omits `design.json`, including the chat transcript and draft. The maximum upload is 40 MiB. There is no checkout, shipment, automatic email, or address collection.

## Environment

Run commands from `website/` using the Bun version pinned in `package.json`. Keep credentials in Cloudflare Worker secrets in production and in a gitignored `.dev.vars` for local development. Use separate development credentials and storage. The static export contains no runtime secrets.

| Setting | Value |
| --- | --- |
| `SITE_URL` | Canonical origin, with no trailing slash |
| `RXLAB_CLIENT_ID`, `RXLAB_CLIENT_SECRET` | Confidential RxLab OAuth client with `openid read:profile read:email` |
| `SESSION_SECRET` | Random secret of at least 32 bytes. Rotating it invalidates active sessions. |
| `TURSO_DATABASE_URL`, `TURSO_AUTH_TOKEN` | libSQL database URL and a token with read and insert access to `waitlist` |
| `S3_ENDPOINT` | `https://<account-id>.r2.cloudflarestorage.com`, without a bucket name or trailing slash |
| `S3_REGION`, `S3_BUCKET` | `auto` and the private bucket name |
| `S3_ACCESS_KEY_ID`, `S3_SECRET_ACCESS_KEY` | R2 Object Read & Write credentials scoped to this bucket |

Register the exact callback `https://vibehardware.dev/api/auth/callback`. For development, use a separate registration with a callback matching the local HTTPS origin. The sign-in flow uses PKCE and an encrypted ten-minute state cookie. Sessions last 24 hours. The Worker discards the RxLab access token after reading the profile.

## Storage

Apply `worker/schema.sql` to the waitlist database before starting the Worker. Use a private R2 bucket with public access disabled. For a new production bucket, apply the browser upload policy and expire temporary uploads after one day.

```sh
bunx wrangler r2 bucket cors set vibehardware-designs --file worker/cors.json
bunx wrangler r2 bucket lifecycle add vibehardware-designs ExpirePending pending/ --expire-days 1
```

The browser uploads to a five-minute presigned S3 URL under `pending/`. The Worker validates the stored archive, copies the checked version to `designs/`, then inserts the signup. Use the row's `object_key` to retrieve the ZIP privately. If a database outage interrupts the final insert, check for an unreferenced copy before any manual cleanup. Treat submitted firmware and model files as untrusted.

## Verification

```sh
bun install --frozen-lockfile
bun test
WORKERS_CI=1 SITE_URL=https://vibehardware.dev bun run build
bunx wrangler deploy --dry-run
```

Use `bunx wrangler dev --local --local-protocol https` with a matching `SITE_URL` to run both the exported site and Worker. For frontend-only development, run `bun run dev`.

To run the full suite, install Chromium once with `bun --bun playwright install --only-shell chromium`. Start the regular production build with `bun run build && bun run start`, then run `bun run test` from a second terminal. This runs the unit tests followed by Playwright. The browser tests simulate the waitlist API. A live smoke test still needs a registered RxLab client, private bucket, and Turso credentials.
