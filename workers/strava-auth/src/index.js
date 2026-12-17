const GITHUB_REPO_URL = "https://github.com/mhcoffin/ride";
const STRAVA_TOKEN_URL = "https://www.strava.com/oauth/token";
const RIDE_CALLBACK_BASE = "ride://strava-callback";

const ALLOWED_CALLBACK_PARAMS = ["code", "error", "state", "scope"];
const MAX_BODY_BYTES = 4096;
const MAX_PARAM_LENGTH = 512;

const SECURITY_HEADERS = {
  "Cache-Control": "no-store",
  "X-Content-Type-Options": "nosniff",
  "Referrer-Policy": "no-referrer"
};

function jsonResponse(status, payload, extraHeaders = {}) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      ...SECURITY_HEADERS,
      ...extraHeaders
    }
  });
}

function jsonError(status, code, message, extraHeaders = {}) {
  return jsonResponse(status, { error: code, message }, extraHeaders);
}

function methodNotAllowed(allowedMethod) {
  return jsonError(
    405,
    "method_not_allowed",
    `Method not allowed. Expected ${allowedMethod}.`,
    { Allow: allowedMethod }
  );
}

function hasControlChars(value) {
  for (let i = 0; i < value.length; i += 1) {
    const code = value.charCodeAt(i);
    if (code < 0x20 || code === 0x7f) {
      return true;
    }
  }
  return false;
}

function validateOAuthTokenField(value, fieldName) {
  if (typeof value !== "string") {
    return { ok: false, message: `Field '${fieldName}' must be a non-empty string.` };
  }
  const trimmed = value.trim();
  if (trimmed.length === 0 || trimmed.length > MAX_PARAM_LENGTH) {
    return { ok: false, message: `Field '${fieldName}' must be between 1 and ${MAX_PARAM_LENGTH} characters.` };
  }
  if (trimmed !== value || /\s/.test(trimmed) || hasControlChars(trimmed)) {
    return { ok: false, message: `Field '${fieldName}' contains invalid characters.` };
  }
  return { ok: true, value: trimmed };
}

async function readBoundedJSONBody(request) {
  const contentType = request.headers.get("content-type") ?? "";
  const mediaType = contentType.split(";")[0].trim().toLowerCase();
  if (mediaType !== "application/json") {
    return {
      ok: false,
      response: jsonError(415, "unsupported_media_type", "Content-Type must be application/json.")
    };
  }

  const contentLengthHeader = request.headers.get("content-length");
  if (contentLengthHeader !== null) {
    if (!/^\d+$/.test(contentLengthHeader.trim())) {
      return {
        ok: false,
        response: jsonError(400, "invalid_request", "Invalid Content-Length header.")
      };
    }
    const declaredLength = Number(contentLengthHeader.trim());
    if (declaredLength > MAX_BODY_BYTES) {
      return {
        ok: false,
        response: jsonError(413, "payload_too_large", `Request body exceeds ${MAX_BODY_BYTES} bytes.`)
      };
    }
  }

  if (!request.body) {
    return {
      ok: false,
      response: jsonError(400, "invalid_request", "Request body is required.")
    };
  }

  const reader = request.body.getReader();
  const chunks = [];
  let totalBytes = 0;

  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) {
        break;
      }
      totalBytes += value.byteLength;
      if (totalBytes > MAX_BODY_BYTES) {
        await reader.cancel().catch(() => {});
        return {
          ok: false,
          response: jsonError(413, "payload_too_large", `Request body exceeds ${MAX_BODY_BYTES} bytes.`)
        };
      }
      chunks.push(value);
    }
  } catch {
    return {
      ok: false,
      response: jsonError(400, "invalid_request", "Could not read request body.")
    };
  }

  const combined = new Uint8Array(totalBytes);
  let offset = 0;
  for (const chunk of chunks) {
    combined.set(chunk, offset);
    offset += chunk.byteLength;
  }

  let rawText;
  try {
    rawText = new TextDecoder("utf-8", { fatal: true }).decode(combined);
  } catch {
    return {
      ok: false,
      response: jsonError(400, "invalid_utf8", "Request body must be valid UTF-8.")
    };
  }

  let parsed;
  try {
    parsed = JSON.parse(rawText);
  } catch {
    return {
      ok: false,
      response: jsonError(400, "invalid_json", "Request body must be valid JSON.")
    };
  }

  if (parsed === null || typeof parsed !== "object" || Array.isArray(parsed)) {
    return {
      ok: false,
      response: jsonError(400, "invalid_request", "Request body must be a JSON object.")
    };
  }

  return { ok: true, body: parsed };
}

function readStravaEnv(env) {
  const clientId = typeof env?.STRAVA_CLIENT_ID === "string" ? env.STRAVA_CLIENT_ID.trim() : "";
  const clientSecret = typeof env?.STRAVA_CLIENT_SECRET === "string" ? env.STRAVA_CLIENT_SECRET.trim() : "";
  if (!clientId || !clientSecret) {
    return null;
  }
  return { clientId, clientSecret };
}

function sanitizeAthlete(athlete) {
  if (!athlete || typeof athlete !== "object" || Array.isArray(athlete)) {
    return undefined;
  }
  const clean = {};
  if (typeof athlete.id === "number" && Number.isFinite(athlete.id)) {
    clean.id = athlete.id;
  }
  if (typeof athlete.firstname === "string") {
    clean.firstname = athlete.firstname;
  }
  if (typeof athlete.lastname === "string") {
    clean.lastname = athlete.lastname;
  }
  if (typeof athlete.username === "string") {
    clean.username = athlete.username;
  }
  return Object.keys(clean).length > 0 ? clean : undefined;
}

function sanitizeSuccessTokenPayload(data) {
  if (
    !data ||
    typeof data !== "object" ||
    Array.isArray(data) ||
    typeof data.access_token !== "string" ||
    data.access_token.length === 0 ||
    typeof data.refresh_token !== "string" ||
    data.refresh_token.length === 0 ||
    typeof data.expires_at !== "number" ||
    !Number.isFinite(data.expires_at)
  ) {
    return null;
  }

  const payload = {
    access_token: data.access_token,
    refresh_token: data.refresh_token,
    expires_at: data.expires_at
  };

  if (typeof data.token_type === "string" && data.token_type.length > 0) {
    payload.token_type = data.token_type;
  }
  if (typeof data.expires_in === "number" && Number.isFinite(data.expires_in)) {
    payload.expires_in = data.expires_in;
  }

  const athlete = sanitizeAthlete(data.athlete);
  if (athlete !== undefined) {
    payload.athlete = athlete;
  }

  return payload;
}

function publicUpstreamErrorMessage(status) {
  switch (status) {
    case 400:
      return "Strava rejected the OAuth token request.";
    case 401:
      return "Strava authorization expired or was revoked.";
    case 403:
      return "Strava denied access for this OAuth request.";
    case 429:
      return "Strava API rate limit exceeded. Please try again shortly.";
    case 502:
      return "Strava OAuth service returned an upstream error.";
    default:
      return "Strava rejected the OAuth token request.";
  }
}

async function forwardStravaTokenRequest(stravaParams, env, fetchImpl) {
  const credentials = readStravaEnv(env);
  if (!credentials) {
    return jsonError(
      500,
      "server_misconfigured",
      "Strava OAuth broker is not configured."
    );
  }

  let upstream;
  try {
    upstream = await fetchImpl(STRAVA_TOKEN_URL, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Accept: "application/json"
      },
      body: JSON.stringify({
        client_id: credentials.clientId,
        client_secret: credentials.clientSecret,
        ...stravaParams
      })
    });
  } catch {
    return jsonError(
      502,
      "upstream_unreachable",
      "Could not reach Strava OAuth token endpoint."
    );
  }

  if (!upstream.ok) {
    const status = upstream.status >= 400 && upstream.status < 500 ? upstream.status : 502;
    return jsonError(status, "strava_oauth_error", publicUpstreamErrorMessage(status));
  }

  let upstreamData = null;
  try {
    upstreamData = await upstream.json();
  } catch {
    upstreamData = null;
  }

  const sanitized = sanitizeSuccessTokenPayload(upstreamData);
  if (!sanitized) {
    return jsonError(
      502,
      "invalid_upstream_response",
      "Strava returned an unexpected token payload."
    );
  }

  return jsonResponse(200, sanitized);
}

function handleCallback(request, url) {
  if (request.method !== "GET") {
    return methodNotAllowed("GET");
  }

  const encodedPairs = [];
  for (const key of ALLOWED_CALLBACK_PARAMS) {
    const values = url.searchParams.getAll(key);
    if (values.length > 1) {
      return jsonError(400, "invalid_request", `Duplicate callback query parameter '${key}'.`);
    }
    if (values.length === 1) {
      const value = values[0];
      if (value.length > MAX_PARAM_LENGTH || hasControlChars(value)) {
        return jsonError(400, "invalid_request", `Invalid callback query parameter '${key}'.`);
      }
      encodedPairs.push(`${key}=${encodeURIComponent(value)}`);
    }
  }

  const location =
    encodedPairs.length > 0
      ? `${RIDE_CALLBACK_BASE}?${encodedPairs.join("&")}`
      : RIDE_CALLBACK_BASE;

  return new Response(null, {
    status: 302,
    headers: {
      Location: location,
      ...SECURITY_HEADERS
    }
  });
}

async function handleExchange(request, env, fetchImpl) {
  if (request.method !== "POST") {
    return methodNotAllowed("POST");
  }

  const parsed = await readBoundedJSONBody(request);
  if (!parsed.ok) {
    return parsed.response;
  }

  const codeCheck = validateOAuthTokenField(parsed.body.code, "code");
  if (!codeCheck.ok) {
    return jsonError(400, "invalid_request", codeCheck.message);
  }

  return forwardStravaTokenRequest(
    {
      grant_type: "authorization_code",
      code: codeCheck.value
    },
    env,
    fetchImpl
  );
}

async function handleRefresh(request, env, fetchImpl) {
  if (request.method !== "POST") {
    return methodNotAllowed("POST");
  }

  const parsed = await readBoundedJSONBody(request);
  if (!parsed.ok) {
    return parsed.response;
  }

  const tokenCheck = validateOAuthTokenField(parsed.body.refresh_token, "refresh_token");
  if (!tokenCheck.ok) {
    return jsonError(400, "invalid_request", tokenCheck.message);
  }

  return forwardStravaTokenRequest(
    {
      grant_type: "refresh_token",
      refresh_token: tokenCheck.value
    },
    env,
    fetchImpl
  );
}

export async function handleRequest(request, env, options = {}) {
  const fetchImpl = options.fetchImpl ?? fetch;
  let url;
  try {
    url = new URL(request.url);
  } catch {
    return jsonError(400, "invalid_request", "Malformed request URL.");
  }

  switch (url.pathname) {
    case "/":
      if (request.method !== "GET") {
        return methodNotAllowed("GET");
      }
      return new Response(null, {
        status: 302,
        headers: {
          Location: GITHUB_REPO_URL,
          ...SECURITY_HEADERS
        }
      });

    case "/strava/callback":
      return handleCallback(request, url);

    case "/strava/exchange":
      return handleExchange(request, env, fetchImpl);

    case "/strava/refresh":
      return handleRefresh(request, env, fetchImpl);

    default:
      return jsonError(404, "not_found", "Not found.");
  }
}

export default {
  async fetch(request, env) {
    return handleRequest(request, env);
  }
};
