import type { Context, Env } from "./types";
import { authRoute, session } from "./auth";
import { designPath, waitlist } from "./waitlist";

async function api(request: Request, env: Env, ctx?: Context) {
  const url = new URL(request.url);
  if (url.origin !== env.SITE_URL) {
    if (request.method === "GET" && url.pathname === "/api/waitlist") {
      return Response.json({ error: "sign-in" }, { status: 401 });
    }
    if (request.method === "GET" && url.pathname === "/api/auth/login") {
      return Response.redirect(env.SITE_URL + url.pathname + url.search, 302);
    }
    return Response.json({ error: "origin" }, { status: 403 });
  }
  if ((request.method === "POST" || request.method === "DELETE") && request.headers.get("Origin") !== env.SITE_URL) {
    return Response.json({ error: "origin" }, { status: 403 });
  }
  if (request.method === "POST") {
    if (request.headers.get("Content-Type")?.split(";")[0] !== "application/json") {
      return Response.json({ error: "origin" }, { status: 403 });
    }
    if (!request.headers.has("Content-Length") || Number(request.headers.get("Content-Length")) > 1024) {
      return Response.json({ error: "size" }, { status: 413 });
    }
  }
  if (url.pathname.startsWith("/api/auth/")) return authRoute(request, env);
  if (!["/api/waitlist", "/api/waitlist/upload"].includes(url.pathname) && !designPath.test(url.pathname)) {
    return new Response(null, { status: 404 });
  }
  const user = await session(request, env);
  if (!user) return Response.json({ error: "sign-in" }, { status: 401 });
  return waitlist(request, env, user, ctx);
}

export default {
  async fetch(request: Request, env: Env, ctx?: Context) {
    if (!new URL(request.url).pathname.startsWith("/api/")) return env.ASSETS?.fetch(request) ?? new Response(null, { status: 404 });
    try {
      const response = await api(request, env, ctx);
      if (!response.headers.has("Location")) response.headers.set("Cache-Control", "no-store");
      return response;
    } catch (failure) {
      console.error("API request failed:", request.method, new URL(request.url).pathname, failure instanceof Error ? failure.message : "Unknown error");
      return Response.json({ error: "unavailable" }, { status: 503, headers: { "Cache-Control": "no-store" } });
    }
  },
};
