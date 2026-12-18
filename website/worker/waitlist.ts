import type { Account, Design } from "../lib/types";
import type { Context, QueryResult, StorageEnv, User } from "./types";
import { AwsClient, AwsV4Signer } from "aws4fetch";
import { MAX_BYTES, validateDesign } from "../lib/design";
import { sendConfirmation } from "./confirmation";

/** Each account can keep this many designs on the waitlist. */
export const MAX_DESIGNS = 20;
export const designPath = /^\/api\/waitlist\/([a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12})$/;
const uuid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
const columns = "id, design_name, status, status_note, size_bytes, created_at, updated_at";

const error = (status: number, error: string) => Response.json({ error }, { status });

async function query(env: StorageEnv, sql: string, values: (string | number)[]) {
  const url = env.TURSO_DATABASE_URL.replace(/^libsql:/, "https:");
  const args = values.map(value => ({ type: typeof value === "number" ? "integer" : "text", value: String(value) }));
  const response = await fetch(url + "/v2/pipeline", {
    method: "POST", redirect: "manual", signal: AbortSignal.timeout(10000),
    headers: { Authorization: "Bearer " + env.TURSO_AUTH_TOKEN, "Content-Type": "application/json" },
    body: JSON.stringify({ requests: [{ type: "execute", stmt: { sql, args } }, { type: "close" }] }),
  });
  if (!response.ok) throw new Error("Database unavailable");
  const [result]: QueryResult[] = (await response.json()).results;
  if (result.type !== "ok") throw new Error("Database query failed");
  return result.response.result.rows.map(row => row.map(cell => cell.value));
}

const design = ([id, name, status, note, size, createdAt, updatedAt]: (string | null)[]): Design =>
  ({ id: id!, name: name!, status: status as Design["status"], note: note ?? null, size: Number(size), createdAt: createdAt!, updatedAt: updatedAt! });

async function designs(env: StorageEnv, user: User): Promise<Account> {
  const rows = await query(env, `SELECT ${columns} FROM designs WHERE rxlab_id = ? ORDER BY created_at DESC, id`, [user.sub]);
  return { email: user.email, limit: MAX_DESIGNS, designs: rows.map(design) };
}

function credentials(env: StorageEnv) {
  return {
    region: env.S3_REGION, service: "s3", accessKeyId: env.S3_ACCESS_KEY_ID,
    secretAccessKey: env.S3_SECRET_ACCESS_KEY, retries: 1,
  };
}

async function uploadPath(user: User, id: string) {
  const hash = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(user.sub));
  const prefix = Array.from(new Uint8Array(hash), byte => byte.toString(16).padStart(2, "0")).join("");
  return prefix + "/" + id + ".zip";
}

async function storedDesign(env: StorageEnv, user: User, id: string, method: string) {
  if (method !== "GET" && method !== "DELETE") return error(405, "method");
  const [row] = await query(env, "SELECT object_key, design_name FROM designs WHERE id = ? AND rxlab_id = ?", [id, user.sub]);
  if (!row) return error(404, "not-found");
  const [key, name] = row;
  const bucket = env.S3_ENDPOINT + "/" + env.S3_BUCKET + "/";
  const s3 = new AwsClient(credentials(env));
  if (method === "DELETE") {
    // Remove the staging copy first so retrying registration can't restore the ZIP.
    // Keep the row until both deletes succeed so the owner can retry a failed request.
    for (const path of ["pending/" + await uploadPath(user, id), key]) {
      const result = await s3.fetch(bucket + path, {
        method: "DELETE", redirect: "manual", signal: AbortSignal.timeout(15000),
      });
      if (!result.ok && result.status !== 404) return error(503, "unavailable");
    }
    await query(env, "DELETE FROM designs WHERE id = ? AND rxlab_id = ?", [id, user.sub]);
    return new Response(null, { status: 204 });
  }
  const object = await s3.fetch(bucket + key, {
    redirect: "manual", signal: AbortSignal.timeout(25000),
  });
  if (!object.ok) return error(object.status === 404 ? 404 : 503, "unavailable");
  const headers = new Headers({
    "Content-Type": "application/zip",
    "Content-Disposition": "attachment; filename*=UTF-8''" + encodeURIComponent(name + ".zip"),
    "X-Content-Type-Options": "nosniff",
  });
  const length = object.headers.get("content-length");
  if (length) headers.set("Content-Length", length);
  return new Response(object.body, { headers });
}

export async function waitlist(request: Request, env: StorageEnv, user: User, ctx?: Context) {
  const { pathname } = new URL(request.url);
  const single = pathname.match(designPath);
  if (single) return storedDesign(env, user, single[1], request.method);
  const upload = pathname === "/api/waitlist/upload";
  if (!upload && pathname !== "/api/waitlist") return error(404, "not-found");
  if (request.method === "GET" && !upload) return Response.json(await designs(env, user));
  if (request.method !== "POST") return error(405, "method");
  const { success } = await env.UPLOAD_LIMIT.limit({ key: user.sub });
  if (!success) return error(429, "busy");
  const input = await request.json().catch(() => null);
  if (!input) return error(400, "invalid");

  const bucket = env.S3_ENDPOINT + "/" + env.S3_BUCKET + "/";
  if (upload) {
    const { size } = input;
    if (!Number.isSafeInteger(size) || size < 1 || size > MAX_BYTES) return error(400, "invalid");
    const [[count]] = await query(env, "SELECT count(*) FROM designs WHERE rxlab_id = ?", [user.sub]);
    if (Number(count) >= MAX_DESIGNS) return error(409, "full");
    const id = crypto.randomUUID();
    const path = await uploadPath(user, id);
    // Sign the browser's exact body length and require a write-once staging key.
    const signer = new AwsV4Signer({
      ...credentials(env), method: "PUT", signQuery: true, allHeaders: true,
      url: bucket + "pending/" + path + "?X-Amz-Expires=300",
      headers: { "Content-Type": "application/zip", "Content-Length": String(size), "If-None-Match": "*" },
    });
    return Response.json({ url: (await signer.sign()).url.href, id });
  }

  const { id, locale } = input;
  if (typeof id !== "string" || !uuid.test(id)) return error(400, "invalid");
  // A retried request for a design that was already saved returns it unchanged.
  const [saved] = await query(env, `SELECT ${columns} FROM designs WHERE id = ? AND rxlab_id = ?`, [id, user.sub]);
  if (saved) return Response.json({ ...(await designs(env, user)), design: design(saved) });

  const path = await uploadPath(user, id);
  const s3 = new AwsClient(credentials(env));
  const object = await s3.fetch(bucket + "pending/" + path, { redirect: "manual", signal: AbortSignal.timeout(25000) });
  if (!object.ok) {
    if (object.status !== 404) console.error("Reading pending upload failed:", object.status);
    return error(object.status === 404 ? 422 : 503, "upload");
  }
  const size = Number(object.headers.get("content-length"));
  const etag = object.headers.get("etag");
  if (!etag || !Number.isSafeInteger(size) || size < 1 || size > MAX_BYTES) return error(422, "invalid");
  const bytes = new Uint8Array(await object.arrayBuffer());
  if (bytes.length !== size) return error(422, "invalid");
  let name;
  try {
    name = validateDesign(bytes);
  } catch {
    return error(422, "invalid");
  }

  // Only promote the exact object we validated. S3 expires abandoned staging files.
  const key = "designs/" + path;
  const copy = await s3.fetch(bucket + key, {
    method: "PUT", redirect: "manual", signal: AbortSignal.timeout(15000),
    headers: { "x-amz-copy-source": "/" + env.S3_BUCKET + "/pending/" + path, "x-amz-copy-source-if-match": etag },
  });
  const copied = copy.ok && (await copy.text()).includes("<CopyObjectResult");
  if (!copied) {
    console.error("Copying upload to designs/ failed:", copy.status);
    return error(503, "upload");
  }
  // The count check and insert run as one statement, so parallel tabs can't exceed the limit.
  const [row] = await query(env, `INSERT INTO designs (id, rxlab_id, email, design_name, object_key, size_bytes)
    SELECT ?, ?, ?, ?, ?, ? WHERE (SELECT count(*) FROM designs WHERE rxlab_id = ?) < ?
    ON CONFLICT (id) DO NOTHING RETURNING ${columns}`,
    [id, user.sub, user.email, name, key, size, user.sub, MAX_DESIGNS]);
  if (!row) {
    // Another tab may have saved this upload first. Otherwise the account is full.
    const [winner] = await query(env, `SELECT ${columns} FROM designs WHERE id = ? AND rxlab_id = ?`, [id, user.sub]);
    if (winner) return Response.json({ ...(await designs(env, user)), design: design(winner) });
    await s3.fetch(bucket + key, { method: "DELETE", redirect: "manual" });
    return error(409, "full");
  }
  // The design is already saved, so a delivery failure only skips the email.
  const confirmation = sendConfirmation(env, { designId: id, email: user.email, designName: name, locale })
    .catch(failure => console.error("Waitlist confirmation email failed:", failure.message));
  if (ctx) ctx.waitUntil(confirmation);
  else await confirmation;
  return Response.json({ ...(await designs(env, user)), design: design(row) });
}
