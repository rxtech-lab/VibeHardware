import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import test from "node:test";
import { MAX_BYTES, prepareDesign } from "../lib/design.js";
import { waitlist } from "../worker/waitlist.js";

const env = {
  UPLOAD_LIMIT: { limit: async () => ({ success: true }) },
  TURSO_DATABASE_URL: "libsql://example.turso.io", TURSO_AUTH_TOKEN: "test-token",
  S3_ENDPOINT: "https://test.r2.cloudflarestorage.com", S3_BUCKET: "test-bucket", S3_REGION: "auto",
  S3_ACCESS_KEY_ID: "key", S3_SECRET_ACCESS_KEY: "secret",
};
const alice = { sub: "alice", email: "alice@example.org" };
const bob = { sub: "bob", email: "bob@example.org" };
const demo = readFileSync(new URL("../../Demo/Voice Pad/Voice Pad.zip", import.meta.url));
const { bytes, name } = await prepareDesign([new File([demo], "Voice Pad.zip")]);

function api(user, body, suffix = "") {
  const options = body && { method: "POST", body: JSON.stringify(body) };
  return waitlist(new Request("https://example.org/api/waitlist" + suffix, options), env, user);
}

function setup(t) {
  const db = new DatabaseSync(":memory:");
  db.exec(readFileSync(new URL("../worker/schema.sql", import.meta.url), "utf8"));
  t.after(() => db.close());
  const objects = new Map();
  t.mock.method(globalThis, "fetch", async (input, init) => {
    const request = new Request(input, init);
    const { method, headers } = request;
    if (request.url === "https://example.turso.io/v2/pipeline") {
      assert.equal(headers.get("authorization"), "Bearer test-token");
      const { requests: [{ stmt }, close] } = await request.json();
      assert.equal(close.type, "close");
      const args = stmt.args.map(arg => arg.type === "integer" ? Number(arg.value) : arg.value);
      const rows = db.prepare(stmt.sql).all(...args).map(row => Object.values(row).map(value => ({ value })));
      return Response.json({ results: [{ type: "ok", response: { result: { rows } } }] });
    }
    const { origin, pathname } = new URL(request.url);
    assert.equal(origin, env.S3_ENDPOINT);
    assert.match(headers.get("authorization"), /^AWS4-HMAC-SHA256 /);
    if (method === "GET") {
      const data = objects.get(pathname);
      if (!data) return new Response(null, { status: 404 });
      return new Response(data, { headers: { "Content-Length": String(data.length), ETag: '"demo"' } });
    }
    assert.equal(method, "PUT");
    const source = pathname.replace("/designs/", "/pending/");
    assert.equal(headers.get("x-amz-copy-source"), source);
    assert.equal(headers.get("x-amz-copy-source-if-match"), '"demo"');
    objects.set(pathname, objects.get(source));
    return new Response("<CopyObjectResult/>");
  });
  return { db, objects };
}

test("throttle repeated upload attempts by account before contacting storage", async t => {
  const limiter = t.mock.method(env.UPLOAD_LIMIT, "limit", async () => ({ success: false }));
  const fetch = t.mock.method(globalThis, "fetch", async () => Response.error());
  assert.equal((await api(alice, { size: 42 }, "/upload")).status, 429);
  assert.deepEqual(limiter.mock.calls[0].arguments, [{ key: alice.sub }]);
  assert.equal(fetch.mock.callCount(), 0);
});

test("presign a bounded write-once upload, isolate accounts and register the validated design once", async t => {
  const { db, objects } = setup(t);
  const size = bytes.length;
  const { id, url } = await (await api(alice, { size }, "/upload")).json();
  const { origin, pathname, searchParams } = new URL(url);
  assert.equal(origin, env.S3_ENDPOINT);
  assert.match(pathname, /^\/test-bucket\/pending\/[a-f0-9]{64}\//);
  assert.ok(pathname.endsWith("/" + id + ".zip"));
  assert.equal(searchParams.get("X-Amz-SignedHeaders"), "content-length;content-type;host;if-none-match");
  assert.equal(searchParams.get("X-Amz-Expires"), "300");
  assert.match(searchParams.get("X-Amz-Signature"), /^[a-f0-9]{64}$/);
  objects.set(pathname, bytes);
  assert.equal((await api(bob, { id })).status, 422);
  const result = await (await api(alice, { id, email: bob.email, name: "fake" })).json();
  assert.equal(result.email, alice.email);
  assert.equal(result.entry.name, name);
  assert.ok(Date.parse(result.entry.joinedAt));
  assert.deepEqual(await (await api(alice)).json(), result);
  assert.deepEqual(await (await api(alice, { id })).json(), result);
  assert.deepEqual(await (await api(alice, { size }, "/upload")).json(), result);
  assert.deepEqual(await (await api(bob)).json(), { email: bob.email, entry: null });
  const rows = db.prepare("SELECT * FROM waitlist").all();
  assert.equal(rows.length, 1);
  assert.equal(rows[0].size_bytes, size);
  assert.equal(rows[0].object_key, pathname.replace("/test-bucket/pending/", "designs/"));
  assert.equal(objects.get("/test-bucket/" + rows[0].object_key), bytes);
});

test("reject invalid sizes, paths, missing uploads and malformed designs before registration", async t => {
  const { db, objects } = setup(t);
  for (const size of [0, 1.5, "100", MAX_BYTES + 1]) {
    assert.equal((await api(alice, { size }, "/upload")).status, 400);
  }
  assert.equal((await api(alice, { id: "../bob" })).status, 400);
  const { id, url } = await (await api(alice, { size: 3 }, "/upload")).json();
  assert.equal((await api(alice, { id })).status, 422);
  objects.set(new URL(url).pathname, Uint8Array.of(1, 2, 3));
  assert.equal((await api(alice, { id })).status, 422);
  assert.equal(objects.size, 1);
  assert.equal(db.prepare("SELECT count(*) AS n FROM waitlist").get().n, 0);
});
