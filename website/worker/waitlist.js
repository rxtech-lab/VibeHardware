import { AwsClient, AwsV4Signer } from "aws4fetch";
import { MAX_BYTES, validateDesign } from "../lib/design.js";

const error = (status, error) => Response.json({ error }, { status });

async function query(env, sql, values) {
  const url = env.TURSO_DATABASE_URL.replace(/^libsql:/, "https:");
  const args = values.map(value => ({ type: typeof value === "number" ? "integer" : "text", value: String(value) }));
  const response = await fetch(url + "/v2/pipeline", {
    method: "POST", redirect: "manual", signal: AbortSignal.timeout(10000),
    headers: { Authorization: "Bearer " + env.TURSO_AUTH_TOKEN, "Content-Type": "application/json" },
    body: JSON.stringify({ requests: [{ type: "execute", stmt: { sql, args } }, { type: "close" }] }),
  });
  if (!response.ok) throw new Error("Database unavailable");
  const [result] = (await response.json()).results;
  if (result.type !== "ok") throw new Error("Database query failed");
  return result.response.result.rows[0]?.map(cell => cell.value);
}

async function registration(env, user) {
  const row = await query(env, "SELECT design_name, joined_at, email FROM waitlist WHERE rxlab_id = ?", [user.sub]);
  return { email: row?.[2] ?? user.email, entry: row ? { name: row[0], joinedAt: row[1] } : null };
}

function credentials(env) {
  return {
    region: env.S3_REGION, service: "s3", accessKeyId: env.S3_ACCESS_KEY_ID,
    secretAccessKey: env.S3_SECRET_ACCESS_KEY, retries: 1,
  };
}

async function uploadPath(user, id) {
  const hash = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(user.sub));
  const prefix = Array.from(new Uint8Array(hash), byte => byte.toString(16).padStart(2, "0")).join("");
  return prefix + "/" + id + ".zip";
}

export async function waitlist(request, env, user) {
  const { pathname } = new URL(request.url);
  const upload = pathname === "/api/waitlist/upload";
  if (!upload && pathname !== "/api/waitlist") return error(404, "not-found");
  if (request.method === "GET" && !upload) return Response.json(await registration(env, user));
  if (request.method !== "POST") return error(405, "method");
  const { success } = await env.UPLOAD_LIMIT.limit({ key: user.sub });
  if (!success) return error(429, "busy");
  const input = await request.json().catch(() => null);
  if (!input) return error(400, "invalid");
  const existing = await registration(env, user);
  if (existing.entry) return Response.json(existing);

  const bucket = env.S3_ENDPOINT + "/" + env.S3_BUCKET + "/";
  if (upload) {
    const { size } = input;
    if (!Number.isSafeInteger(size) || size < 1 || size > MAX_BYTES) return error(400, "invalid");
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

  const { id } = input;
  if (typeof id !== "string" || !/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(id)) {
    return error(400, "invalid");
  }
  const path = await uploadPath(user, id);
  const s3 = new AwsClient(credentials(env));
  const object = await s3.fetch(bucket + "pending/" + path, { redirect: "manual", signal: AbortSignal.timeout(25000) });
  if (!object.ok) return error(object.status === 404 ? 422 : 503, "upload");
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
  if (!copy.ok || !(await copy.text()).includes("<CopyObjectResult")) return error(503, "upload");
  const row = await query(env, `INSERT INTO waitlist (rxlab_id, email, design_name, object_key, size_bytes)
    VALUES (?, ?, ?, ?, ?) ON CONFLICT (rxlab_id) DO NOTHING RETURNING design_name, joined_at`,
    [user.sub, user.email, name, key, size]);
  if (!row) {
    // Another tab may have finished a different upload for this account first.
    const [winner] = await query(env, "SELECT object_key FROM waitlist WHERE rxlab_id = ?", [user.sub]);
    if (winner !== key) await s3.fetch(bucket + key, { method: "DELETE", redirect: "manual" });
    return Response.json(await registration(env, user));
  }
  return Response.json({ email: user.email, entry: { name: row[0], joinedAt: row[1] } });
}
