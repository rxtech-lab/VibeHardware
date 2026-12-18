// Development only: `next.config.mjs` enables the `.dev.js` extension for `next dev`.
// Runs the Cloudflare Worker's API with settings from `website/.env` (and `.env.local`,
// which overrides it).
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { parseEnv } from "node:util";
import worker from "../../../worker/index.js";

const required = [
  "RXLAB_CLIENT_ID", "RXLAB_CLIENT_SECRET", "SESSION_SECRET", "TURSO_DATABASE_URL", "TURSO_AUTH_TOKEN",
  "S3_ENDPOINT", "S3_ACCESS_KEY_ID", "S3_SECRET_ACCESS_KEY",
];
const optional = ["S3_BUCKET", "S3_REGION", "FLOWCY_URL", "FLOWCY_EMAIL_TOKEN"];
const defaults = { S3_BUCKET: "vibehardware-designs", S3_REGION: "auto", FLOWCY_URL: "https://flowcy.dev" };

// Read the files on each request: Next's own env reload doesn't reliably reach route
// handlers, so edits would otherwise need a dev server restart. Pass the Worker only
// the settings it declares, never the whole process environment.
function settings() {
  const files = [".env", ".env.local"].map(name => join(process.cwd(), name)).filter(existsSync);
  const parsed = Object.assign({}, ...files.map(file => parseEnv(readFileSync(file, "utf8"))));
  const vars = {};
  for (const key of [...required, ...optional]) {
    const value = parsed[key] ?? process.env[key];
    if (value) vars[key] = value;
  }
  return vars;
}

// Stand-in for the Worker's rate-limit binding: 10 requests per minute per key.
const hits = new Map();
const UPLOAD_LIMIT = {
  async limit({ key }) {
    const now = Date.now();
    const recent = (hits.get(key) ?? []).filter(time => now - time < 60000);
    recent.push(now);
    hits.set(key, recent);
    return { success: recent.length <= 10 };
  },
};

async function handle(request) {
  const env = { ...defaults, ...settings(), UPLOAD_LIMIT };
  // The Worker only trusts its own origin. Locally that's the dev server.
  env.SITE_URL = new URL(request.url).origin;
  const missing = required.filter(key => !env[key]);
  // A bucket in the endpoint path still lets uploads work but breaks the server-side copy.
  if (env.S3_ENDPOINT && URL.canParse(env.S3_ENDPOINT) && new URL(env.S3_ENDPOINT).pathname !== "/") {
    missing.push("S3_ENDPOINT (without a bucket name or path)");
  }
  if (missing.length) {
    return Response.json({ error: "unconfigured", missing }, { status: 503, headers: { "Cache-Control": "no-store" } });
  }
  return worker.fetch(request, env, { waitUntil: promise => promise.catch(() => {}) });
}

export { handle as GET, handle as POST };
