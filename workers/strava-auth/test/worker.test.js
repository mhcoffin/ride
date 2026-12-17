import test from "node:test";
import assert from "node:assert/strict";
import { handleRequest } from "../src/index.js";

const VALID_ENV = {
  STRAVA_CLIENT_ID: "123456",
  STRAVA_CLIENT_SECRET: "super-secret-value-never-leak"
};

test("GET / redirects to the Ride GitHub repository", async () => {
  const res = await handleRequest(new Request("https://broker.example.workers.dev/"), VALID_ENV);
  assert.equal(res.status, 302);
  assert.equal(res.headers.get("location"), "https://github.com/mhcoffin/ride");
  assert.equal(res.headers.get("cache-control"), "no-store");
});

test("POST / returns 405 Method Not Allowed", async () => {
  const res = await handleRequest(
    new Request("https://broker.example.workers.dev/", { method: "POST" }),
    VALID_ENV
  );
  assert.equal(res.status, 405);
  assert.equal(res.headers.get("allow"), "GET");
});

test("GET /strava/callback forwards only expected Strava query parameters to ride://strava-callback", async () => {
  const req = new Request(
    "https://broker.example.workers.dev/strava/callback?code=abc123&state=nonce-42&scope=read,activity:write&redirect_uri=https://evil.example&next=//evil.example&extra=ignored"
  );
  const res = await handleRequest(req, VALID_ENV);

  assert.equal(res.status, 302);
  assert.equal(res.headers.get("cache-control"), "no-store");
  assert.equal(res.headers.get("referrer-policy"), "no-referrer");

  const location = res.headers.get("location");
  assert.ok(location?.startsWith("ride://strava-callback?"));
  assert.ok(!location.includes("evil.example"));
  assert.ok(!location.includes("redirect_uri"));
  assert.ok(!location.includes("extra"));

  const parsed = new URL(location);
  assert.equal(parsed.protocol, "ride:");
  assert.equal(parsed.host, "strava-callback");
  assert.equal(parsed.searchParams.get("code"), "abc123");
  assert.equal(parsed.searchParams.get("state"), "nonce-42");
  assert.equal(parsed.searchParams.get("scope"), "read,activity:write");
  assert.equal(parsed.searchParams.get("error"), null);
});

test("GET /strava/callback forwards error parameter and encodes spaces with %20", async () => {
  const req = new Request(
    "https://broker.example.workers.dev/strava/callback?error=access%20denied&state=nonce-99"
  );
  const res = await handleRequest(req, VALID_ENV);

  assert.equal(res.status, 302);
  const location = res.headers.get("location");
  assert.equal(location, "ride://strava-callback?error=access%20denied&state=nonce-99");
});

test("GET /strava/callback with no parameters redirects cleanly to ride://strava-callback", async () => {
  const res = await handleRequest(
    new Request("https://broker.example.workers.dev/strava/callback"),
    VALID_ENV
  );
  assert.equal(res.status, 302);
  assert.equal(res.headers.get("location"), "ride://strava-callback");
});

test("GET /strava/callback rejects overly long or control-character parameters", async () => {
  const tooLong = "a".repeat(600);
  const longRes = await handleRequest(
    new Request(`https://broker.example.workers.dev/strava/callback?code=${tooLong}`),
    VALID_ENV
  );
  assert.equal(longRes.status, 400);

  const crlfRes = await handleRequest(
    new Request("https://broker.example.workers.dev/strava/callback?state=ok%0d%0aSet-Cookie:x=1"),
    VALID_ENV
  );
  assert.equal(crlfRes.status, 400);

  const dupRes = await handleRequest(
    new Request("https://broker.example.workers.dev/strava/callback?code=one&code=two"),
    VALID_ENV
  );
  assert.equal(dupRes.status, 400);
});

test("POST /strava/exchange exchanges authorization code via Strava and returns token + athlete", async () => {
  let capturedURL = null;
  let capturedBody = null;

  const mockFetch = async (url, init) => {
    capturedURL = url;
    capturedBody = JSON.parse(init.body);
    return new Response(
      JSON.stringify({
        token_type: "Bearer",
        expires_at: 1799999999,
        expires_in: 21600,
        refresh_token: "rt-new-1",
        access_token: "at-new-1",
        athlete: {
          id: 9001,
          firstname: "Ada",
          lastname: "Lovelace",
          email: "should-not-be-forwarded@example.com"
        }
      }),
      { status: 200, headers: { "Content-Type": "application/json" } }
    );
  };

  const req = new Request("https://broker.example.workers.dev/strava/exchange", {
    method: "POST",
    headers: { "Content-Type": "application/json; charset=utf-8" },
    body: JSON.stringify({ code: "auth-code-xyz" })
  });

  const res = await handleRequest(req, VALID_ENV, { fetchImpl: mockFetch });
  assert.equal(res.status, 200);
  assert.equal(res.headers.get("cache-control"), "no-store");

  assert.equal(capturedURL, "https://www.strava.com/oauth/token");
  assert.deepEqual(capturedBody, {
    client_id: "123456",
    client_secret: "super-secret-value-never-leak",
    grant_type: "authorization_code",
    code: "auth-code-xyz"
  });

  const rawText = await res.text();
  assert.ok(!rawText.includes("super-secret-value-never-leak"));
  const body = JSON.parse(rawText);
  assert.deepEqual(body, {
    token_type: "Bearer",
    expires_at: 1799999999,
    expires_in: 21600,
    refresh_token: "rt-new-1",
    access_token: "at-new-1",
    athlete: {
      id: 9001,
      firstname: "Ada",
      lastname: "Lovelace"
    }
  });
});

test("POST /strava/refresh refreshes token via Strava", async () => {
  let capturedBody = null;

  const mockFetch = async (_url, init) => {
    capturedBody = JSON.parse(init.body);
    return new Response(
      JSON.stringify({
        token_type: "Bearer",
        expires_at: 1800003600,
        expires_in: 21600,
        refresh_token: "rt-rotated-2",
        access_token: "at-rotated-2"
      }),
      { status: 200, headers: { "Content-Type": "application/json" } }
    );
  };

  const req = new Request("https://broker.example.workers.dev/strava/refresh", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ refresh_token: "rt-old-1" })
  });

  const res = await handleRequest(req, VALID_ENV, { fetchImpl: mockFetch });
  assert.equal(res.status, 200);
  assert.deepEqual(capturedBody, {
    client_id: "123456",
    client_secret: "super-secret-value-never-leak",
    grant_type: "refresh_token",
    refresh_token: "rt-old-1"
  });

  const body = await res.json();
  assert.equal(body.access_token, "at-rotated-2");
  assert.equal(body.refresh_token, "rt-rotated-2");
  assert.equal(body.expires_at, 1800003600);
});

test("POST /strava/exchange and /strava/refresh enforce strict method, media type, JSON, and body size validation", async () => {
  const wrongMethod = await handleRequest(
    new Request("https://broker.example.workers.dev/strava/exchange", { method: "GET" }),
    VALID_ENV
  );
  assert.equal(wrongMethod.status, 405);
  assert.equal(wrongMethod.headers.get("allow"), "POST");

  const wrongContentType = await handleRequest(
    new Request("https://broker.example.workers.dev/strava/exchange", {
      method: "POST",
      headers: { "Content-Type": "text/plain" },
      body: JSON.stringify({ code: "abc" })
    }),
    VALID_ENV
  );
  assert.equal(wrongContentType.status, 415);

  const invalidJSON = await handleRequest(
    new Request("https://broker.example.workers.dev/strava/exchange", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: "{not-json"
    }),
    VALID_ENV
  );
  assert.equal(invalidJSON.status, 400);

  const invalidUTF8 = await handleRequest(
    new Request("https://broker.example.workers.dev/strava/exchange", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: new Uint8Array([0x7b, 0x22, 0x63, 0x6f, 0x64, 0x65, 0x22, 0x3a, 0x22, 0xff, 0xfe, 0x22, 0x7d])
    }),
    VALID_ENV
  );
  assert.equal(invalidUTF8.status, 400);

  const arrayJSON = await handleRequest(
    new Request("https://broker.example.workers.dev/strava/refresh", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: "[]"
    }),
    VALID_ENV
  );
  assert.equal(arrayJSON.status, 400);

  const missingCode = await handleRequest(
    new Request("https://broker.example.workers.dev/strava/exchange", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ code: "   " })
    }),
    VALID_ENV
  );
  assert.equal(missingCode.status, 400);

  const whitespaceToken = await handleRequest(
    new Request("https://broker.example.workers.dev/strava/refresh", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ refresh_token: "bad token" })
    }),
    VALID_ENV
  );
  assert.equal(whitespaceToken.status, 400);

  // Oversized body via Content-Length
  const bigBody = JSON.stringify({ code: "x".repeat(5000) });
  const oversizedHeader = await handleRequest(
    new Request("https://broker.example.workers.dev/strava/exchange", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "Content-Length": String(bigBody.length)
      },
      body: bigBody
    }),
    VALID_ENV
  );
  assert.equal(oversizedHeader.status, 413);

  // Oversized streamed body without Content-Length header
  const stream = new ReadableStream({
    start(controller) {
      controller.enqueue(new Uint8Array(3000).fill(0x61));
      controller.enqueue(new Uint8Array(3000).fill(0x61));
      controller.close();
    }
  });
  const oversizedStream = await handleRequest(
    new Request("https://broker.example.workers.dev/strava/exchange", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: stream,
      duplex: "half"
    }),
    VALID_ENV
  );
  assert.equal(oversizedStream.status, 413);
});

test("Worker handles missing env secrets and upstream errors without leaking secrets", async () => {
  const missingEnvRes = await handleRequest(
    new Request("https://broker.example.workers.dev/strava/exchange", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ code: "valid-code" })
    }),
    { STRAVA_CLIENT_ID: "123456" }
  );
  assert.equal(missingEnvRes.status, 500);
  const missingText = await missingEnvRes.text();
  assert.ok(!missingText.includes("123456"));

  const upstream401 = await handleRequest(
    new Request("https://broker.example.workers.dev/strava/refresh", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ refresh_token: "revoked-token" })
    }),
    VALID_ENV,
    {
      fetchImpl: async () =>
        new Response(
          JSON.stringify({
            message: `Authorization Error: ${VALID_ENV.STRAVA_CLIENT_SECRET}`,
            errors: [{ resource: "RefreshToken", field: "client_secret", code: VALID_ENV.STRAVA_CLIENT_SECRET }]
          }),
          { status: 401, headers: { "Content-Type": "application/json" } }
        )
    }
  );
  assert.equal(upstream401.status, 401);
  const raw401 = await upstream401.text();
  assert.ok(!raw401.includes(VALID_ENV.STRAVA_CLIENT_SECRET));
  const err401 = JSON.parse(raw401);
  assert.equal(err401.error, "strava_oauth_error");
  assert.equal(err401.message, "Strava authorization expired or was revoked.");

  const upstream500 = await handleRequest(
    new Request("https://broker.example.workers.dev/strava/exchange", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ code: "valid-code" })
    }),
    VALID_ENV,
    {
      fetchImpl: async () => new Response("Internal error", { status: 503 })
    }
  );
  assert.equal(upstream500.status, 502);

  const networkError = await handleRequest(
    new Request("https://broker.example.workers.dev/strava/exchange", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ code: "valid-code" })
    }),
    VALID_ENV,
    {
      fetchImpl: async () => {
        throw new Error("socket closed");
      }
    }
  );
  assert.equal(networkError.status, 502);

  const unknownPath = await handleRequest(
    new Request("https://broker.example.workers.dev/unknown"),
    VALID_ENV
  );
  assert.equal(unknownPath.status, 404);
});
