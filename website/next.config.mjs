import { PHASE_DEVELOPMENT_SERVER } from "next/constants.js";

/**
 * Production is a static export served by the Cloudflare Worker. In `next dev`,
 * `app/api/[...path]/route.dev.js` runs the same Worker code for `/api/*`, so
 * sign-in and the dashboard work locally. The `.dev.js` extension keeps that
 * route out of every build.
 */
export default function config(phase) {
  if (process.env.WORKERS_CI === "1") return { output: "export" };
  if (phase === PHASE_DEVELOPMENT_SERVER) return { pageExtensions: ["dev.js", "js", "jsx"] };
  return {};
}
