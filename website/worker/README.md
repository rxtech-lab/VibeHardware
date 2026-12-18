# Assembly and delivery waitlist

The website is a Next.js static export. The Cloudflare Worker handles `/api/*` on the same origin. The header’s “Assembly & delivery” link opens the dashboard. Older `/?waitlist=…` links redirect there.

Each verified RxLab account can share up to 20 designs. Turso stores one row per design: its upload ID, account ID, contact email, filename, private object key, byte count, review status, an optional note for the owner, and UTC submission and update times. The browser prepares a ZIP of the project manifest, circuit, assembly instructions, firmware and referenced USDZ models. It omits `design.json`, including the chat transcript and draft. The maximum upload is 40 MiB. After a design is saved, the Worker emails one confirmation in the visitor's language through Flowcy's admin email API (`POST /api/v1/admin/emails`), with a link to the dashboard. The idempotency key `vibehardware-design:<design ID>` stops duplicates, and a failed email never fails the submission. There is no checkout, shipment, or address collection.

## Dashboard

`/dashboard` (and `/zh-CN/dashboard`, `/zh-TW/dashboard`, `/ja/dashboard`) lists the signed-in account's designs, newest first, with their status. Opening a design downloads it from the Worker and shows its status timeline, a 3D assembly preview with an exploded view, the assembly steps and the firmware, all in the page. Visitors sign in and share designs from the dashboard. Sign-in (`/api/auth/login?locale=<locale>`) always returns to the localized dashboard.

| Route | Purpose |
| --- | --- |
| `GET /api/waitlist` | `{ email, limit, designs: [{ id, name, status, note, size, createdAt, updatedAt }] }` |
| `POST /api/waitlist/upload` `{ size }` | Five-minute presigned PUT URL and upload ID. `409 full` at the limit. |
| `POST /api/waitlist` `{ id, locale }` | Validates and saves the upload. Returns the list and the saved `design`. Retries return the same design. |
| `GET /api/waitlist/<id>` | Streams the owner's stored ZIP. Other accounts get `404`. |
| `DELETE /api/waitlist/<id>` | After dashboard confirmation, removes the owner's staging and saved ZIPs, then the design row. Returns `204`, or `404` for missing or unowned designs. |

Status values are `received`, `reviewing`, `accepted`, `building`, `shipped` and `declined`. Staff update a design in Turso:

```sql
UPDATE designs SET status = 'accepted', status_note = 'Ready for the first batch.',
  updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now') WHERE id = '<design ID>';
```

## Environment

Run commands from `website/` using the Bun version pinned in `package.json`. For local development, copy `.env.example` to `.env` and fill it in. `.env` is gitignored. Both `next dev` and `wrangler dev` read it. Don't also keep a `.dev.vars`: when one exists, Wrangler ignores `.env`. In production, keep credentials in Cloudflare Worker secrets. To upload them from a production env file, run `bunx wrangler secret bulk .env.production`. Use separate development credentials and storage. The static export contains no runtime secrets.

| Setting | Value |
| --- | --- |
| `SITE_URL` | Canonical origin, with no trailing slash |
| `RXLAB_CLIENT_ID`, `RXLAB_CLIENT_SECRET` | Confidential RxLab OAuth client with `openid read:profile read:email` |
| `SESSION_SECRET` | Random secret of at least 32 bytes. Rotating it invalidates active sessions. |
| `TURSO_DATABASE_URL`, `TURSO_AUTH_TOKEN` | libSQL database URL and a token with read, insert and delete access to `designs` |
| `S3_ENDPOINT` | `https://<account-id>.r2.cloudflarestorage.com`, without a bucket name or trailing slash |
| `S3_REGION`, `S3_BUCKET` | `auto` and the private bucket name |
| `S3_ACCESS_KEY_ID`, `S3_SECRET_ACCESS_KEY` | R2 Object Read & Write credentials scoped to this bucket |
| `FLOWCY_URL` | Flowcy origin, `https://flowcy.dev` in `wrangler.jsonc` |
| `FLOWCY_EMAIL_TOKEN` | Flowcy access token with only the admin `email:write:all` scope. Create it in Flowcy settings as an admin. Without it, the Worker skips the email. |

Register the exact callback `https://vibehardware.dev/api/auth/callback`. For development, use a separate registration with a callback matching the local HTTPS origin. The sign-in flow uses PKCE and an encrypted ten-minute state cookie. Sessions last 24 hours. The Worker discards the RxLab access token after reading the profile.

## Google Analytics

Set `NEXT_PUBLIC_GA_MEASUREMENT_ID` to the GA4 web stream ID (`G-…`) in the **production build environment** and rebuild the site. The static export embeds this public ID. Adding it to Worker runtime secrets won't enable tracking. Leave it empty for local and preview builds.

Each localized page uses the [Google tag's automatic page view](https://developers.google.com/analytics/devguides/collection/ga4/views). The tag receives the page and referrer URLs without query strings or fragments. Custom events omit emails, design names, IDs and file contents.

| Event | When it fires |
| --- | --- |
| `section_view` | Half the showcase or delivery heading becomes visible, once per section per page load |
| `cta_click` | A visitor follows a dashboard, sign-in or project GitHub link |
| `panel_open` | A visitor opens the editor, model importer or film |
| `model_import`, `film_complete` | A model opens successfully or the film ends |
| `design_upload_open`, `design_view` | The dashboard opens the upload dialog or a design, including the preview after submission |
| `design_submitted`, `design_deleted` | The API confirms a save or deletion |

Check GA4 Realtime after deployment. For breakdowns, register `site_locale`, `section_name`, `destination`, `placement` and `panel` as event-scoped custom dimensions. To test locally, set `NEXT_PUBLIC_GA_MEASUREMENT_ID=G-TEST123456` for both `bun run build` and `bun --bun playwright test tests/analytics.spec.ts`. Start the built site with `bun run start` before running the tests. The analytics tests intercept the Google script.

## Storage

Run `bun run db:migrate` before starting the Worker. It applies `worker/schema.sql`, then each file in `worker/migrations/` that hasn't run yet, to the database in `.env`. A `_migrations` table records which files have run. To migrate production, run `bun --env-file=.env.production scripts/migrate.ts`. A database created before the dashboard has a `waitlist` table with one design per account. `0001-designs.sql` copies those rows into `designs`. On a newer database, the script skips that copy. Use a private R2 bucket with public access disabled. For a new production bucket, apply the browser upload policy and expire temporary uploads after one day.

```sh
bunx wrangler r2 bucket cors set vibehardware-designs --file worker/cors.json
bunx wrangler r2 bucket lifecycle add vibehardware-designs ExpirePending pending/ --expire-days 1
```

To upload from `next dev` at `http://localhost:3000`, apply `worker/cors.dev.json` instead. It also allows the production origin.

The browser uploads to a five-minute presigned S3 URL under `pending/`. The Worker validates the stored archive, copies the checked version to `designs/`, then inserts the design. Use the row's `object_key` to retrieve the ZIP privately. Owners download their own designs through the Worker, so the bucket's CORS policy still only needs `PUT`. If a database outage interrupts the final insert, check for an unreferenced copy before any manual cleanup. Treat submitted firmware and model files as untrusted.

## Verification

```sh
bun install --frozen-lockfile
bun run typecheck
bun test
WORKERS_CI=1 SITE_URL=https://vibehardware.dev bun run build
bunx wrangler deploy --dry-run
```

`bun run dev` serves `/api/*` too. `app/api/[...path]/route.dev.ts` runs the Worker code with settings from `.env`, using the dev server's origin as `SITE_URL`. Until every required setting is filled in, the dashboard lists the missing ones. Register `http://localhost:3000/api/auth/callback` with a development RxLab client, and use development Turso and R2 credentials. The route only exists in `next dev`; builds ignore the `.dev.ts` extension.

Use `bunx wrangler dev --local --local-protocol https` with a matching `SITE_URL` to run both the exported site and Worker. For frontend-only development, run `bun run dev`.

To run the full suite, install Chromium once with `bun --bun playwright install --only-shell chromium`. Start the regular production build with `bun run build && bun run start`, then run `bun run test` from a second terminal. This runs the unit tests followed by Playwright. The browser tests simulate the waitlist API. A live smoke test still needs a registered RxLab client, private bucket, and Turso credentials.
