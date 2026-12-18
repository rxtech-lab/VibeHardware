import type { Locale } from "../app/locales";
import type { Account, Submission } from "./types";

/** Same-origin JSON call to the Worker. Resolves `null` when the visitor isn't signed in. */
export function api(path: "waitlist"): Promise<Account | null>;
export function api(path: "waitlist", data: { id: string; locale: Locale }): Promise<Submission | null>;
export function api(path: "waitlist/upload", data: { size: number }): Promise<{ id: string; url: string } | null>;
export function api(path: "auth/logout", data: Record<string, never>): Promise<{ ok: true } | null>;
export async function api(path: string, data?: object): Promise<unknown> {
  const response = await fetch("/api/" + path, {
    cache: "no-store", signal: AbortSignal.timeout(data ? 60000 : 15000),
    ...(data && { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(data) }),
  });
  if (response.status === 401) return null;
  if (response.status === 429) throw new Error("limited");
  if (response.status === 409) throw new Error("full");
  if (response.status === 503) {
    // Only the local `next dev` API reports missing settings.
    const body = await response.json().catch(() => null);
    throw Object.assign(new Error("error"), { missing: body?.error === "unconfigured" ? body.missing : undefined });
  }
  if (!response.ok) throw new Error(response.status === 422 ? "invalid" : "error");
  return response.json();
}
