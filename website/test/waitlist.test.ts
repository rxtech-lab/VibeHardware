import type { Context, StorageEnv, User } from "../worker/types";
import type { Design } from "../lib/types";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import test from "node:test";
import { MAX_BYTES, prepareDesign } from "../lib/design";
import { confirmationEmail } from "../worker/confirmation";
import { MAX_DESIGNS, waitlist } from "../worker/waitlist";

const env: StorageEnv = {
  SITE_URL: "https://vibehardware.dev",
  UPLOAD_LIMIT: { limit: async () => ({ success: true }) },
  TURSO_DATABASE_URL: "libsql://example.turso.io", TURSO_AUTH_TOKEN: "test-token",
  S3_ENDPOINT: "https://test.r2.cloudflarestorage.com", S3_BUCKET: "test-bucket", S3_REGION: "auto",
  S3_ACCESS_KEY_ID: "key", S3_SECRET_ACCESS_KEY: "secret",
};
const alice = { sub: "alice", email: "alice@example.org" };
const bob = { sub: "bob", email: "bob@example.org" };
const demo = readFileSync(new URL("../../Demo/Voice Pad/Voice Pad.zip", import.meta.url));
const { bytes, name } = await prepareDesign([new File([demo], "Voice Pad.zip")]);

function api(user: User, body?: object, suffix = "") {
  const options = body && { method: "POST", body: JSON.stringify(body) };
  return waitlist(new Request("https://example.org/api/waitlist" + suffix, options), env, user);
}

function setup(t: test.TestContext) {
  const db = new DatabaseSync(":memory:");
  db.exec(readFileSync(new URL("../worker/schema.sql", import.meta.url), "utf8"));
  t.after(() => db.close());
  const objects = new Map<string, Uint8Array<ArrayBuffer>>();
  const blockedDeletes = new Set<string>();
  const emails: (ReturnType<typeof confirmationEmail> & { idempotencyKey: string })[] = [];
  t.mock.method(globalThis, "fetch", async (input: RequestInfo | URL, init?: RequestInit) => {
    const request = new Request(input, init);
    const { method, headers } = request;
    if (request.url === "https://flowcy.test/api/v1/admin/emails") {
      assert.equal(method, "POST");
      assert.equal(headers.get("authorization"), "Bearer dpat_test");
      emails.push(await request.json());
      return Response.json({ id: "email", status: "sent", duplicate: false }, { status: emails.length > 1 ? 503 : 201 });
    }
    if (request.url === "https://example.turso.io/v2/pipeline") {
      assert.equal(headers.get("authorization"), "Bearer test-token");
      const { requests: [{ stmt }, close] } = await request.json();
      assert.equal(close.type, "close");
      const args = stmt.args.map((arg: { type: string; value: string }) => arg.type === "integer" ? Number(arg.value) : arg.value);
      const rows = db.prepare(stmt.sql).all(...args).map(row => Object.values(row).map(value => ({ value })));
      return Response.json({ results: [{ type: "ok", response: { result: { rows } } }] });
    }
    const { origin, pathname } = new URL(request.url);
    assert.equal(origin, env.S3_ENDPOINT);
    assert.match(headers.get("authorization")!, /^AWS4-HMAC-SHA256 /);
    if (method === "GET") {
      const data = objects.get(pathname);
      if (!data) return new Response(null, { status: 404 });
      return new Response(data, { headers: { "Content-Length": String(data.length), ETag: '"demo"' } });
    }
    if (method === "DELETE") {
      if (blockedDeletes.has(pathname)) return new Response(null, { status: 403 });
      objects.delete(pathname);
      return new Response(null, { status: 204 });
    }
    assert.equal(method, "PUT");
    const source = pathname.replace("/designs/", "/pending/");
    assert.equal(headers.get("x-amz-copy-source"), source);
    assert.equal(headers.get("x-amz-copy-source-if-match"), '"demo"');
    objects.set(pathname, objects.get(source)!);
    return new Response("<CopyObjectResult/>");
  });
  return { db, objects, emails, blockedDeletes };
}

async function register(user: User, objects: ReturnType<typeof setup>["objects"], locale?: string) {
  const { id, url } = await (await api(user, { size: bytes.length }, "/upload")).json();
  objects.set(new URL(url).pathname, bytes);
  return api(user, { id, locale });
}

test("throttle repeated upload attempts by account before contacting storage", async t => {
  const limiter = t.mock.method(env.UPLOAD_LIMIT, "limit", async () => ({ success: false }));
  const fetch = t.mock.method(globalThis, "fetch", async () => Response.error());
  assert.equal((await api(alice, { size: 42 }, "/upload")).status, 429);
  assert.deepEqual(limiter.mock.calls[0].arguments, [{ key: alice.sub }]);
  assert.equal(fetch.mock.callCount(), 0);
});

test("presign a bounded write-once upload, isolate accounts and register each validated design once", async t => {
  const { db, objects } = setup(t);
  const size = bytes.length;
  const { id, url } = await (await api(alice, { size }, "/upload")).json();
  const { origin, pathname, searchParams } = new URL(url);
  assert.equal(origin, env.S3_ENDPOINT);
  assert.match(pathname, /^\/test-bucket\/pending\/[a-f0-9]{64}\//);
  assert.ok(pathname.endsWith("/" + id + ".zip"));
  assert.equal(searchParams.get("X-Amz-SignedHeaders"), "content-length;content-type;host;if-none-match");
  assert.equal(searchParams.get("X-Amz-Expires"), "300");
  assert.match(searchParams.get("X-Amz-Signature")!, /^[a-f0-9]{64}$/);
  objects.set(pathname, bytes);
  assert.equal((await api(bob, { id })).status, 422);
  const result = await (await api(alice, { id, email: bob.email, name: "fake", status: "shipped" })).json();
  assert.equal(result.email, alice.email);
  assert.equal(result.limit, MAX_DESIGNS);
  assert.deepEqual(Object.keys(result.design).sort(), ["createdAt", "id", "name", "note", "size", "status", "updatedAt"]);
  assert.equal(result.design.id, id);
  assert.equal(result.design.name, name);
  assert.equal(result.design.status, "received");
  assert.equal(result.design.size, size);
  assert.ok(Date.parse(result.design.createdAt));
  assert.deepEqual(result.designs, [result.design]);
  // Retrying the same upload returns the saved design and doesn't add a row.
  assert.deepEqual((await (await api(alice, { id })).json()).designs, [result.design]);
  assert.deepEqual(await (await api(alice)).json(), { email: alice.email, limit: MAX_DESIGNS, designs: [result.design] });
  assert.deepEqual(await (await api(bob)).json(), { email: bob.email, limit: MAX_DESIGNS, designs: [] });
  const rows = db.prepare("SELECT * FROM designs").all();
  assert.equal(rows.length, 1);
  assert.equal(rows[0].rxlab_id, "alice");
  assert.equal(rows[0].object_key, pathname.replace("/test-bucket/pending/", "designs/"));
  assert.equal(objects.get("/test-bucket/" + rows[0].object_key), bytes);

  // The same account can share more designs. The newest is listed first.
  db.prepare("UPDATE designs SET created_at = '2026-01-01T00:00:00.000Z'").run();
  const second = (await (await register(alice, objects)).json()).design;
  assert.notEqual(second.id, id);
  const { designs } = await (await api(alice)).json();
  assert.deepEqual(designs.map((d: Design) => d.id), [second.id, id]);
  assert.equal(db.prepare("SELECT count(*) AS n FROM designs WHERE rxlab_id = 'alice'").get()!.n, 2);
});

test("list review status and notes that staff set on a design", async t => {
  const { db, objects } = setup(t);
  const { design } = await (await register(alice, objects)).json();
  db.prepare("UPDATE designs SET status = 'accepted', status_note = 'Ready for the next batch.', updated_at = '2027-01-02T03:04:05.000Z' WHERE id = ?").run(design.id);
  const [listed] = (await (await api(alice)).json()).designs;
  assert.deepEqual(listed, { ...design, status: "accepted", note: "Ready for the next batch.", updatedAt: "2027-01-02T03:04:05.000Z" });
  assert.throws(() => db.prepare("UPDATE designs SET status = 'paid'").run());
});

test("stream a stored design only to its owner", async t => {
  const { objects } = setup(t);
  const { design } = await (await register(alice, objects)).json();
  const get = (user: User, id = design.id) => waitlist(new Request("https://example.org/api/waitlist/" + id), env, user);
  const response = await get(alice);
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("content-type"), "application/zip");
  assert.equal(response.headers.get("content-length"), String(bytes.length));
  assert.equal(response.headers.get("x-content-type-options"), "nosniff");
  assert.match(response.headers.get("content-disposition")!, /^attachment; filename\*=UTF-8''.+\.zip$/);
  assert.deepEqual(new Uint8Array(await response.arrayBuffer()), bytes);
  assert.equal((await get(bob)).status, 404);
  assert.equal((await get(alice, crypto.randomUUID())).status, 404);
  const post = new Request("https://example.org/api/waitlist/" + design.id, { method: "POST", body: "{}" });
  assert.equal((await waitlist(post, env, alice)).status, 405);
  assert.equal((await waitlist(new Request("https://example.org/api/waitlist/../x"), env, alice)).status, 404);
});

function remove(user: User, id: string) {
  return waitlist(new Request(env.SITE_URL + "/api/waitlist/" + id, { method: "DELETE" }), env, user);
}

test("only the owner can delete a design and its staged and saved ZIPs", async t => {
  const { objects } = setup(t);
  const { design } = await (await register(alice, objects)).json();
  const other = (await (await register(alice, objects)).json()).design;
  const before = [...objects.keys()];
  assert.equal((await remove(bob, design.id)).status, 404);
  assert.deepEqual([...objects.keys()], before);
  assert.equal((await remove(alice, design.id)).status, 204);
  assert.deepEqual([...objects.keys()], before.filter(path => path.endsWith(other.id + ".zip")));
  assert.deepEqual((await (await api(alice)).json()).designs, [other]);
  assert.equal((await api(alice, undefined, "/" + design.id)).status, 404);
  assert.equal((await remove(alice, design.id)).status, 404);
  assert.equal((await api(alice, { id: design.id })).status, 422);
});

test("a failed ZIP deletion leaves the design listed and allows retry", async t => {
  const { objects, blockedDeletes } = setup(t);
  const { design } = await (await register(alice, objects)).json();
  blockedDeletes.add([...objects.keys()].find(path => path.includes("/designs/"))!);
  assert.equal((await remove(alice, design.id)).status, 503);
  assert.deepEqual((await (await api(alice)).json()).designs, [design]);
  assert.equal((await api(alice, undefined, "/" + design.id)).status, 200);
  blockedDeletes.clear();
  assert.equal((await remove(alice, design.id)).status, 204);
  assert.equal(objects.size, 0);
  assert.deepEqual((await (await api(alice)).json()).designs, []);
});

test("cap the number of designs per account at upload and at registration", async t => {
  const { db, objects } = setup(t);
  const insert = db.prepare("INSERT INTO designs (id, rxlab_id, email, design_name, object_key, size_bytes) VALUES (?, 'alice', 'a', 'x', ?, 1)");
  // A ticket issued just before the account fills up is still refused at registration.
  const { id, url } = await (await api(alice, { size: bytes.length }, "/upload")).json();
  objects.set(new URL(url).pathname, bytes);
  for (let i = 0; i < MAX_DESIGNS; i++) insert.run("filler-" + i, "designs/filler-" + i);
  const late = await api(alice, { id });
  assert.equal(late.status, 409);
  assert.deepEqual(await late.json(), { error: "full" });
  assert.ok(![...objects.keys()].some(key => key.startsWith("/test-bucket/designs/")));
  const ticket = await api(alice, { size: bytes.length }, "/upload");
  assert.equal(ticket.status, 409);
  assert.equal(db.prepare("SELECT count(*) AS n FROM designs").get()!.n, MAX_DESIGNS);
  // Other accounts are unaffected.
  assert.equal((await register(bob, objects)).status, 200);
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
  assert.equal(db.prepare("SELECT count(*) AS n FROM designs").get()!.n, 0);
});

test("email one localized confirmation through Flowcy for each saved design", async t => {
  Object.assign(env, { FLOWCY_URL: "https://flowcy.test/", FLOWCY_EMAIL_TOKEN: "dpat_test" });
  t.after(() => { delete env.FLOWCY_URL; delete env.FLOWCY_EMAIL_TOKEN; });
  const { db, objects, emails } = setup(t);
  const waits: Promise<unknown>[] = [];
  const ctx: Context = { waitUntil: promise => waits.push(promise) };
  const { id, url } = await (await api(alice, { size: bytes.length }, "/upload")).json();
  objects.set(new URL(url).pathname, bytes);
  const request = new Request("https://example.org/api/waitlist", { method: "POST", body: JSON.stringify({ id, locale: "ja" }) });
  assert.equal((await waitlist(request, env, alice, ctx)).status, 200);
  assert.equal(waits.length, 1);
  await Promise.all(waits);
  assert.equal(emails.length, 1);
  assert.deepEqual(emails[0], {
    to: alice.email, fromName: "VibeHardware", idempotencyKey: "vibehardware-design:" + id,
    ...confirmationEmail("ja", name, "https://vibehardware.dev"),
  });
  assert.match(emails[0].subject, /順番待ちに登録しました/);
  assert.ok(emails[0].html.includes('href="https://vibehardware.dev/ja/dashboard"'));
  assert.ok(emails[0].text.includes("https://vibehardware.dev/ja/dashboard"));
  // Retrying the same upload returns the saved design without emailing again.
  assert.equal((await (await api(alice, { id, locale: "ja" })).json()).design.id, id);
  assert.equal(emails.length, 1);
  // A failed email never fails a saved design; unknown locales fall back to English.
  assert.equal((await register(alice, objects, "xx")).status, 200);
  assert.equal(emails[1].subject, "VibeHardware: You’re on the waitlist");
  assert.notEqual(emails[1].idempotencyKey, emails[0].idempotencyKey);
  assert.ok(emails[1].text.includes("https://vibehardware.dev/dashboard"));
  assert.equal(db.prepare("SELECT count(*) AS n FROM designs").get()!.n, 2);
});

test("skip the confirmation without a Flowcy token and escape the design name", async t => {
  const { objects, emails } = setup(t);
  assert.equal((await register(alice, objects)).status, 200);
  assert.equal(emails.length, 0);
  const { html, text } = confirmationEmail("en", "<b>Pad</b> & \"co\"", "https://vibehardware.dev");
  assert.ok(html.includes("&#60;b&#62;Pad&#60;/b&#62; &#38; &#34;co&#34;"));
  assert.ok(!html.includes("<b>Pad"));
  assert.ok(text.includes("<b>Pad</b>"));
});

test("migrate one-per-account signups into designs", async () => {
  const db = new DatabaseSync(":memory:");
  db.exec(`CREATE TABLE waitlist (rxlab_id TEXT PRIMARY KEY, email TEXT, design_name TEXT, object_key TEXT, size_bytes INTEGER, joined_at TEXT)`);
  const id = crypto.randomUUID();
  db.prepare("INSERT INTO waitlist VALUES ('alice', 'a@x', 'Pad', ?, 10, '2026-12-17T09:00:00.000Z')").run(`designs/${"a".repeat(64)}/${id}.zip`);
  db.exec(readFileSync(new URL("../worker/schema.sql", import.meta.url), "utf8"));
  for (let i = 0; i < 2; i++) db.exec(readFileSync(new URL("../worker/migrations/0001-designs.sql", import.meta.url), "utf8"));
  assert.deepEqual({ ...db.prepare("SELECT id, rxlab_id, status, created_at, updated_at FROM designs").get() },
    { id, rxlab_id: "alice", status: "received", created_at: "2026-12-17T09:00:00.000Z", updated_at: "2026-12-17T09:00:00.000Z" });
  db.close();
});
