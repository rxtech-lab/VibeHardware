// Development only: `next.config.mjs` enables the `.dev.js` extension for `next dev`.
// Runs the Cloudflare Worker's API with settings from `website/.dev.vars`.
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import worker from "../../../worker/index.js";

const required = [
  "RXLAB_CLIENT_ID", "RXLAB_CLIENT_SECRET", "SESSION_SECRET", "TURSO_DATABASE_URL", "TURSO_AUTH_TOKEN",
  "S3_ENDPOINT", "S3_ACCESS_KEY_ID", "S3_SECRET_ACCESS_KEY",
];
const defaults = { S3_BUCKET: "vibehardware-designs", S3_REGION: "auto", FLOWCY_URL: "https://flowcy.dev" };

// Read on each request so edits apply without restarting the dev server.
function devVars() {
  const file = join(process.cwd(), ".dev.vars");
  if (!existsSync(file)) return {};
  const vars = {};
  for (const line of readFileSync(file, "utf8").split(/\r?\n/)) {
    const match = line.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*$/);
    if (match) vars[match[1]] = match[2].replace(/^(["'])(.*)\1$/, "$2");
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
  const env = { ...defaults, ...devVars(), UPLOAD_LIMIT };
  // The Worker only trusts its own origin. Locally that's the dev server.
  env.SITE_URL = new URL(request.url).origin;
  const missing = required.filter(key => !env[key]);
  if (missing.length) {
    return Response.json({ error: "unconfigured", missing }, { status: 503, headers: { "Cache-Control": "no-store" } });
  }
  return worker.fetch(request, env, { waitUntil: promise => promise.catch(() => {}) });
}

export { handle as GET, handle as POST };
