import type { QueryResult } from "../worker/types";
// Applies worker/schema.sql, then each worker/migrations/*.sql file once, to the
// Turso database in TURSO_DATABASE_URL. Bun loads `.env` automatically; point at
// another database with `bun --env-file=.env.production scripts/migrate.ts`.
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

const root = join(import.meta.dirname, "..", "worker");
const { TURSO_DATABASE_URL: databaseUrl, TURSO_AUTH_TOKEN: token } = process.env;
if (!databaseUrl || !token) {
  console.error("Set TURSO_DATABASE_URL and TURSO_AUTH_TOKEN in website/.env.");
  process.exit(1);
}
if (!/^(libsql|wss|https?):\/\//.test(databaseUrl)) {
  console.error("TURSO_DATABASE_URL must look like libsql://<database>-<org>.turso.io.");
  process.exit(1);
}

const url = databaseUrl.replace(/^(libsql|wss):/, "https:") + "/v2/pipeline";

// Runs requests on one Turso connection and returns each result, failing on the first error.
async function pipeline(requests: (ReturnType<typeof execute> | { type: "sequence"; sql: string })[]) {
  const response = await fetch(url, {
    method: "POST", signal: AbortSignal.timeout(30000),
    headers: { Authorization: "Bearer " + token, "Content-Type": "application/json" },
    body: JSON.stringify({ requests: [...requests, { type: "close" }] }),
  });
  if (!response.ok) throw new Error(`Turso returned ${response.status}: ${await response.text()}`);
  const { results }: { results: QueryResult[] } = await response.json();
  const failed = results.find(result => result.type !== "ok");
  if (failed) throw new Error(failed.error?.message ?? "Query failed");
  return results.slice(0, -1); // Drop the `close` result.
}

const execute = (sql: string, values: string[] = []) =>
  ({ type: "execute", stmt: { sql, args: values.map(value => ({ type: "text", value })) } });

// Runs a whole file, plus an optional bookkeeping statement, in one transaction.
const apply = (sql: string, record?: ReturnType<typeof execute>) => pipeline([
  { type: "sequence", sql: "BEGIN;\n" + sql },
  ...(record ? [record] : []),
  { type: "sequence", sql: "COMMIT;" },
]);

await pipeline([execute(`CREATE TABLE IF NOT EXISTS _migrations (
  name TEXT PRIMARY KEY NOT NULL,
  applied_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
)`)]);

await apply(readFileSync(join(root, "schema.sql"), "utf8"));
console.log("✓ schema.sql");

const [migrationRows, tableRows] = (await pipeline([
  execute("SELECT name FROM _migrations"),
  execute("SELECT name FROM sqlite_master WHERE type = 'table'"),
])).map(result => new Set(result.response.result.rows.map(([cell]) => cell.value)));

const files = readdirSync(join(root, "migrations")).filter(file => file.endsWith(".sql")).sort();
for (const file of files) {
  if (migrationRows.has(file)) continue;
  const sql = readFileSync(join(root, "migrations", file), "utf8");
  const record = execute("INSERT INTO _migrations (name) VALUES (?)", [file]);
  // 0001 copies rows from the legacy `waitlist` table. A database created after the
  // dashboard never had one, so there's nothing to copy.
  if (file.startsWith("0001-") && !tableRows.has("waitlist")) {
    await pipeline([record]);
    console.log(`- ${file} (no waitlist table, nothing to copy)`);
    continue;
  }
  await apply(sql, record);
  console.log(`✓ ${file}`);
}
console.log("Database is up to date.");
