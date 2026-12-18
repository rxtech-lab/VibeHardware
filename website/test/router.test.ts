import type { Env } from "../worker/types";
import assert from "node:assert/strict";
import test from "node:test";
import worker from "../worker/index";

const site = "https://example.test";
const env: Env = {
  SITE_URL: site, RXLAB_CLIENT_ID: "test", RXLAB_CLIENT_SECRET: "test", SESSION_SECRET: "",
  S3_ENDPOINT: "", S3_REGION: "", S3_BUCKET: "", S3_ACCESS_KEY_ID: "", S3_SECRET_ACCESS_KEY: "",
  TURSO_DATABASE_URL: "", TURSO_AUTH_TOKEN: "", UPLOAD_LIMIT: { async limit() { throw new Error("unexpected upload"); } },
};
const json = { Origin: site, "Content-Type": "application/json", "Content-Length": "2" };

async function api(path: string, status: number, init?: RequestInit) {
  const response = await worker.fetch(new Request(new URL(path, site), init), env);
  assert.equal(response.status, status, path);
  assert.equal(response.headers.get("cache-control"), "no-store");
  return response;
}

test("only static pages and assets fall through to ASSETS, preserving its cache headers", async () => {
  const asset = new Response("page", { headers: { "Cache-Control": "public, max-age=60" } });
  const request = new Request(site + "/ja");
  const ASSETS = { fetch(input: Request) { assert.equal(input, request); return asset; } };
  assert.equal(await worker.fetch(request, { ...env, ASSETS }), asset);
  assert.equal(asset.headers.get("cache-control"), "public, max-age=60");
  await api("/api/unknown", 404);
});

test("anonymous visitors must sign in to list, open, upload, or submit a design", async () => {
  await api("/api/waitlist", 401);
  await api("/api/waitlist", 401, { headers: { Cookie: "__Host-vh-session=invalid" } });
  await api("/api/waitlist/" + crypto.randomUUID(), 401);
  await api("/api/waitlist/not-a-design", 404);
  for (const path of ["/api/waitlist/upload", "/api/waitlist"]) {
    await api(path, 401, { method: "POST", headers: json, body: "{}" });
  }
});

test("deleting a design requires the site origin and a signed-in session", async () => {
  const path = "/api/waitlist/" + crypto.randomUUID();
  await api(path, 403, { method: "DELETE" });
  await api(path, 403, { method: "DELETE", headers: { Origin: "https://foreign.example" } });
  await api(path, 401, { method: "DELETE", headers: { Origin: site } });
});

test("alternate hosts start sign-in at the canonical site and reject writes", async () => {
  const alternate = "https://preview.example.test";
  const path = "/api/auth/login?locale=zh-TW";
  const response = await worker.fetch(new Request(alternate + path), env);
  assert.equal(response.status, 302);
  assert.equal(response.headers.get("location"), site + path);
  assert.equal(response.headers.has("set-cookie"), false);
  await api(alternate + "/api/waitlist", 401);
  await api(alternate + "/api/auth/logout", 403, { method: "POST", headers: json, body: "{}" });
});

test("mutations enforce origin, JSON and size limits before routing", async () => {
  const post = (status: number, headers: HeadersInit, body = "{}") => api("/api/auth/logout", status, { method: "POST", headers, body });
  await post(403, { ...json, Origin: "https://foreign.example" });
  await post(403, { ...json, Origin: "" });
  await post(403, { ...json, "Content-Type": "text/plain" });
  await post(413, { Origin: site, "Content-Type": "application/json" });
  await post(413, { ...json, "Content-Length": "1025" }, "{}".padEnd(1025));
  await post(200, { ...json, "Content-Type": "application/json; charset=utf-8" });
  await api("/api/auth/logout", 405);
  await api("/api/auth/login", 405, { method: "POST", headers: json, body: "{}" });
});

test("unconfigured session encryption returns an uncached generic failure", async () => {
  const response = await api("/api/auth/login", 503);
  assert.deepEqual(await response.json(), { error: "unavailable" });
  assert.equal(response.headers.has("set-cookie"), false);
});
