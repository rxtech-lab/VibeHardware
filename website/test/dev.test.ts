import assert from "node:assert/strict";
import test from "node:test";
import { GET } from "../app/api/[...path]/route.dev";

test("loopback sign-in switches to the callback host before setting a flow cookie", async () => {
  const url = "http://localhost:3000/api/auth/login?locale=ja";
  for (const host of ["127.0.0.1:3000", "[::1]:3000"]) {
    // Next normalizes the request URL while preserving the original Host header.
    const response = await GET(new Request(url, { headers: { host } }));
    assert.equal(response.status, 307);
    assert.equal(response.headers.get("location"), url);
    assert.equal(response.headers.has("set-cookie"), false);
  }
});
