import { dashboardRoute } from "../app/locales.js";

const provider = "https://auth.rxlab.app/api/oauth";
const flowCookie = "__Host-vh-flow";
const sessionCookie = "__Host-vh-session";
const encoder = new TextEncoder();
const random = length => crypto.getRandomValues(new Uint8Array(length));
const digest = value => crypto.subtle.digest("SHA-256", encoder.encode(value));
const encode = bytes => btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "");

function cookie(name, value = "", seconds = 0) {
  return `${name}=${value}; Path=/; Max-Age=${seconds}; Secure; HttpOnly; SameSite=Lax`;
}

async function key(env) {
  if (!env.SESSION_SECRET || env.SESSION_SECRET.length < 32) throw new Error("Missing session key");
  return crypto.subtle.importKey("raw", await digest(env.SESSION_SECRET), "AES-GCM", false, ["encrypt", "decrypt"]);
}

// Bind ciphertext to its purpose and deployment even if two environments share a key.
function algorithm(env, name, iv) {
  return { name: "AES-GCM", iv, additionalData: encoder.encode(`${env.SITE_URL}|${env.RXLAB_CLIENT_ID}|${name}`) };
}

async function seal(env, name, data, seconds) {
  const iv = random(12);
  const json = JSON.stringify({ data, expires: Date.now() + seconds * 1000 });
  const encrypted = await crypto.subtle.encrypt(algorithm(env, name, iv), await key(env), encoder.encode(json));
  return cookie(name, encode([...iv, ...new Uint8Array(encrypted)]), seconds);
}

async function read(request, env, name) {
  const value = request.headers.get("cookie")?.split(/;\s*/).find(c => c.startsWith(name + "="))?.slice(name.length + 1);
  if (!value || value.length > 4096) return null;
  try {
    const bytes = Uint8Array.from(atob(value.replaceAll("-", "+").replaceAll("_", "/")), c => c.charCodeAt(0));
    const plain = await crypto.subtle.decrypt(algorithm(env, name, bytes.slice(0, 12)), await key(env), bytes.subarray(12));
    const { expires, data } = JSON.parse(new TextDecoder().decode(plain));
    return Date.now() < expires ? data : null;
  } catch {
    return null;
  }
}

export async function session(request, env) {
  return read(request, env, sessionCookie);
}

function redirect(location, flow = cookie(flowCookie)) {
  return new Response(null, { status: 303, headers: {
    Location: location, "Set-Cookie": flow, "Cache-Control": "no-store", "Referrer-Policy": "no-referrer",
  } });
}

async function rxlab(path, options) {
  const response = await fetch(provider + path, { ...options, redirect: "manual", signal: AbortSignal.timeout(12000) });
  if (!response.ok) throw new Error("RxLab sign-in failed");
  return response.json();
}

export async function authRoute(request, env) {
  const { pathname, searchParams } = new URL(request.url);
  if (pathname === "/api/auth/logout" && request.method === "POST") {
    const response = Response.json({ ok: true }, { headers: { "Cache-Control": "no-store" } });
    response.headers.append("Set-Cookie", cookie(sessionCookie));
    response.headers.append("Set-Cookie", cookie(flowCookie));
    return response;
  }
  if (request.method !== "GET" || pathname === "/api/auth/logout") return new Response(null, { status: 405 });
  if (!env.RXLAB_CLIENT_ID || !env.RXLAB_CLIENT_SECRET) return new Response(null, { status: 503 });
  const client = { client_id: env.RXLAB_CLIENT_ID, redirect_uri: new URL("/api/auth/callback", env.SITE_URL).href };
  if (pathname === "/api/auth/login") {
    const known = ["en", "zh-CN", "zh-TW", "ja"].includes(searchParams.get("locale"));
    const locale = known ? searchParams.get("locale") : "en";
    // Always return to the fixed, localized dashboard, so the path can never leave the site.
    const path = dashboardRoute(locale);
    const verifier = encode(random(32));
    const state = encode(random(32));
    const params = new URLSearchParams({
      ...client, response_type: "code", scope: "openid read:profile read:email", state,
      code_challenge_method: "S256", code_challenge: encode(new Uint8Array(await digest(verifier))),
    });
    return redirect(`${provider}/authorize?${params}`, await seal(env, flowCookie, { state, verifier, path }, 600));
  }
  if (pathname !== "/api/auth/callback") return new Response(null, { status: 404 });
  const flow = await read(request, env, flowCookie);
  const back = status => redirect(`${flow?.path || "/dashboard"}?waitlist=${status}`);
  const code = searchParams.get("code");
  if (!flow || searchParams.get("state") !== flow.state || searchParams.has("error") || !code) {
    return back("auth-error");
  }
  try {
    const token = await rxlab("/token", {
      method: "POST",
      body: new URLSearchParams({
        ...client, client_secret: env.RXLAB_CLIENT_SECRET, grant_type: "authorization_code",
        code, code_verifier: flow.verifier,
      }),
    });
    if (typeof token.access_token !== "string" || !token.access_token) return back("auth-error");
    const { sub, email, email_verified } = await rxlab("/userinfo", {
      headers: { Authorization: "Bearer " + token.access_token },
    });
    if (typeof sub !== "string" || !sub.trim() || sub.length > 255) return back("auth-error");
    if (email_verified !== true || typeof email !== "string" || email.length > 254 || !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) {
      return back("email-error");
    }
    const response = back("open");
    response.headers.append("Set-Cookie", await seal(env, sessionCookie, { sub, email }, 86400));
    return response;
  } catch {
    return back("auth-error");
  }
}
