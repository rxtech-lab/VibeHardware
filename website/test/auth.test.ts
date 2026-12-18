import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import test from "node:test";
import { authRoute, session } from "../worker/auth";

const env = {
  SITE_URL: "https://example.test",
  RXLAB_CLIENT_ID: "test-client",
  RXLAB_CLIENT_SECRET: "test-secret",
  SESSION_SECRET: "test-only-session-key-for-the-worker",
};
const provider = "https://auth.rxlab.app/api/oauth";
const profile = { sub: "user-1", email: "user@example.test", email_verified: true };
const request = (path: string, cookie = "", method = "GET") =>
  new Request(env.SITE_URL + "/api/auth/" + path, { method, headers: { cookie } });
const cookieValue = (header: string) => header.split(";")[0];

async function login(locale = "ja") {
  const response = await authRoute(request("login?locale=" + encodeURIComponent(locale)), env);
  assert.equal(response.status, 303);
  assert.equal(response.headers.get("cache-control"), "no-store");
  const url = new URL(response.headers.get("location")!);
  assert.equal(url.origin + url.pathname, provider + "/authorize");
  const params = url.searchParams;
  const cookie = response.headers.get("set-cookie")!;
  assert.match(cookie, /^__Host-vh-flow=.+; Path=\/; Max-Age=600; Secure; HttpOnly; SameSite=Lax$/);
  return { params, flow: cookieValue(cookie), callback: "callback?code=abc&state=" + params.get("state") };
}

test("RxLab authorization uses S256 and stores only an expiring account session", async t => {
  const mock = t.mock.method(globalThis, "fetch", async (url: RequestInfo | URL) => Response.json(
    url === provider + "/token" ? { access_token: "token-for-test" } : profile,
  ));
  const { flow, params, callback } = await login();
  assert.equal(params.get("client_id"), env.RXLAB_CLIENT_ID);
  assert.equal(params.get("response_type"), "code");
  assert.equal(params.get("redirect_uri"), env.SITE_URL + "/api/auth/callback");
  assert.equal(params.get("scope"), "openid read:profile read:email");
  assert.equal(params.get("code_challenge_method"), "S256");
  assert.match(params.get("state")!, /^[A-Za-z0-9_-]{43}$/);
  assert.ok(!params.has("client_secret") && !params.has("code_verifier"));

  const result = await authRoute(request(callback, flow), env);
  assert.equal(result.status, 303);
  assert.equal(result.headers.get("location"), "/ja/dashboard?waitlist=open");
  assert.equal(mock.mock.callCount(), 2);
  const [[tokenURL, exchange], [userURL, info]] = mock.mock.calls.map(call => call.arguments);
  assert.equal(tokenURL, provider + "/token");
  assert.ok(exchange?.body instanceof URLSearchParams);
  assert.equal(exchange.method, "POST");
  const verifier = exchange.body.get("code_verifier");
  assert.ok(verifier);
  assert.match(verifier, /^[A-Za-z0-9_-]{43}$/);
  assert.equal(createHash("sha256").update(verifier).digest("base64url"), params.get("code_challenge"));
  assert.deepEqual(Object.fromEntries(exchange.body), {
    client_id: env.RXLAB_CLIENT_ID, client_secret: env.RXLAB_CLIENT_SECRET,
    redirect_uri: params.get("redirect_uri"), grant_type: "authorization_code",
    code: "abc", code_verifier: verifier,
  });
  assert.equal(userURL, provider + "/userinfo");
  assert.equal(new Headers(info?.headers).get("Authorization"), "Bearer token-for-test");
  const [cleared, active] = result.headers.getSetCookie();
  assert.match(cleared, /^__Host-vh-flow=; Path=\/; Max-Age=0;/);
  assert.match(active, /^__Host-vh-session=.+; Path=\/; Max-Age=86400; Secure; HttpOnly; SameSite=Lax$/);
  assert.doesNotMatch(active, /token-for-test|user@example.test|test-secret/);

  const cookie = cookieValue(active);
  const signedIn = request("session", "other=1; " + cookie);
  assert.deepEqual(await session(signedIn, env), { sub: profile.sub, email: profile.email });
  assert.equal(await session(signedIn, { ...env, RXLAB_CLIENT_ID: "other" }), null);
  assert.equal(await session(request("session", cookie.replace("=", "=a")), env), null);
  assert.equal(await session(request("session", flow.replace("-flow=", "-session=")), env), null);
  const tomorrow = Date.now() + 86400001;
  t.mock.method(Date, "now", () => tomorrow);
  assert.equal(await session(signedIn, env), null);
});

test("wrong, missing, denied or expired OAuth state cannot start a token exchange", async t => {
  const mock = t.mock.method(globalThis, "fetch", async () => Response.error());
  const { flow, callback } = await login("//untrusted.test");
  for (const req of [
    request(callback), request(callback, flow + "x"), request(callback + "wrong", flow),
    request(callback + "&error=access_denied", flow), request(callback.replace("code=abc", "code="), flow),
  ]) {
    const result = await authRoute(req, env);
    assert.equal(result.headers.get("location"), "/dashboard?waitlist=auth-error");
    assert.doesNotMatch(result.headers.get("set-cookie")!, /vh-session/);
  }
  const later = Date.now() + 600001;
  t.mock.method(Date, "now", () => later);
  const expired = await authRoute(request(callback, flow), env);
  assert.equal(expired.headers.get("location"), "/dashboard?waitlist=auth-error");
  assert.equal(mock.mock.callCount(), 0);
});

test("provider errors and absent or unverified contact details do not create a session", async t => {
  const mock = t.mock.method(globalThis, "fetch", async () => Response.error());
  for (const [token, user, reason] of [
    [null, profile, "auth-error"],
    [{}, profile, "auth-error"],
    [{ access_token: "access" }, null, "auth-error"],
    [{ access_token: "access" }, { ...profile, sub: "" }, "auth-error"],
    [{ access_token: "access" }, { ...profile, email_verified: false }, "email-error"],
    [{ access_token: "access" }, { ...profile, email: null }, "email-error"],
  ]) {
    mock.mock.mockImplementation(async (url: RequestInfo | URL) => {
      const body = url === provider + "/token" ? token : user;
      return body ? Response.json(body) : Response.error();
    });
    const { flow, callback } = await login("zh-CN");
    const result = await authRoute(request(callback, flow), env);
    assert.equal(result.headers.get("location"), "/zh-CN/dashboard?waitlist=" + reason);
    assert.doesNotMatch(result.headers.get("set-cookie")!, /vh-session/);
  }
});

test("logout requires POST and clears both cookies", async () => {
  assert.equal((await authRoute(request("logout"), env)).status, 405);
  const result = await authRoute(request("logout", "", "POST"), env);
  assert.deepEqual(await result.json(), { ok: true });
  const cookies = result.headers.getSetCookie();
  assert.deepEqual(cookies.map(cookieValue).sort(), ["__Host-vh-flow=", "__Host-vh-session="]);
  for (const cookie of cookies) assert.match(cookie, /Max-Age=0;/);
});

test("sign-in always returns to the fixed, localized dashboard", async t => {
  t.mock.method(globalThis, "fetch", async (url: RequestInfo | URL) => Response.json(
    url === provider + "/token" ? { access_token: "token-for-test" } : profile,
  ));
  for (const [query, location] of [
    ["locale=ja&next=dashboard", "/ja/dashboard?waitlist=open"],
    ["next=dashboard", "/dashboard?waitlist=open"],
    ["locale=en&next=dashboard", "/dashboard?waitlist=open"],
    ["locale=zh-TW&next=%2F%2Funtrusted.test", "/zh-TW/dashboard?waitlist=open"],
    ["locale=..%2Fx&next=dashboard", "/dashboard?waitlist=open"],
  ]) {
    const start = await authRoute(request("login?" + query), env);
    const state = new URL(start.headers.get("location")!).searchParams.get("state");
    const result = await authRoute(request("callback?code=abc&state=" + state, cookieValue(start.headers.get("set-cookie")!)), env);
    assert.equal(result.headers.get("location"), location, query);
  }
});
