# Cloudflare Strava OAuth Broker — Setup & Maintenance

Ride uses a stateless Cloudflare Worker (`workers/strava-auth/`) to support 1-click **"Connect with Strava"** sign-in without embedding a Strava `client_secret` in `Ride.app`.

- **Zero stored user data:** No database, KV, or logs of user tokens or activities.
- **Direct uploads:** `.fit` file uploads and status polling go directly from each user's Mac to `https://www.strava.com/api/v3/uploads`. The Worker only handles the OAuth callback redirect and token exchange/refresh.

## Current Deployment

| Setting | Value | Where it lives |
| --- | --- | --- |
| Worker name | `ride-strava-auth` | `workers/strava-auth/wrangler.toml` |
| Cloudflare subdomain | `trride.workers.dev` | Cloudflare account setting |
| Live Worker URL | `https://ride-strava-auth.trride.workers.dev` | `scripts/run.sh` (`DEFAULT_STRAVA_BROKER_URL`) |
| Strava Client ID *(public)* | `305968` | `workers/strava-auth/wrangler.toml` & `scripts/run.sh` |
| Strava Client Secret *(private)* | Stored encrypted on Cloudflare | `npx wrangler secret put STRAVA_CLIENT_SECRET` (never in git) |
| Strava Authorization Callback Domain | `ride-strava-auth.trride.workers.dev` | [strava.com/settings/api](https://www.strava.com/settings/api) |

## Quick Health Check

You can verify the live Worker and confirm its secret is configured at any time:

```bash
# 1. Root redirects to the GitHub repo (expect HTTP 302)
curl -sS -I "https://ride-strava-auth.trride.workers.dev/"

# 2. Callback redirects to ride://strava-callback and drops unknown params (expect HTTP 302)
curl -sS -I "https://ride-strava-auth.trride.workers.dev/strava/callback?code=test&state=abc&scope=read,activity:write&extra=ignored"

# 3. Exchange with a dummy code reaches Strava (expect HTTP 400 strava_oauth_error;
#    HTTP 500 server_misconfigured means STRAVA_CLIENT_ID or STRAVA_CLIENT_SECRET is missing)
curl -sS -i -X POST -H "Content-Type: application/json" \
  -d '{"code":"health-check-invalid"}' \
  "https://ride-strava-auth.trride.workers.dev/strava/exchange"
```

## Ongoing Maintenance

Day-to-day maintenance is minimal: Cloudflare manages TLS certificates and scaling automatically, and the free Workers tier (100,000 requests/day) easily covers thousands of active riders since each sign-in or 6-hour token refresh uses only 1–2 requests.

### 1. Updating & redeploying Worker code
Existing Cloudflare secrets (`STRAVA_CLIENT_SECRET`) persist across deploys:

```bash
cd workers/strava-auth
npm test
npx wrangler deploy
```

### 2. Rotating `STRAVA_CLIENT_SECRET`
If you ever reset the Client Secret in [strava.com/settings/api](https://www.strava.com/settings/api), update Cloudflare immediately so token exchanges and 6-hour refreshes keep working:

```bash
cd workers/strava-auth
npx wrangler secret put STRAVA_CLIENT_SECRET
# Paste the new secret value when prompted (never pass it as a CLI argument)
```

No app rebuild or user reconnect is needed after rotating the secret.

### 3. Increasing Strava's athlete cap (beyond 10 users)
The Strava API app is currently set to the self-service cap of **10 athletes**. When you approach 10 connected riders:

1. Submit Strava's Developer Program / Athlete Capacity Increase form from [developers.strava.com/docs/rate-limits](https://developers.strava.com/docs/rate-limits/).
2. Requirements to keep in mind:
   - The developer Strava account must have an active Strava subscription for the Standard tier (11–9,999 athletes).
   - Ride already uses Strava's official **"Connect with Strava"** button artwork and bold `#FC5200` **"View on Strava"** links.
   - Include screenshots of **Setup → Strava & Rides**, the OAuth sign-in sheet, and a finished ride's **View on Strava** link, and note that the broker is stateless (tokens stored locally on-device, deleted immediately on Disconnect).
   - Typical review turnaround is 7–10 business days (follow up at `developers@strava.com` with your ticket number if stalled).

### 4. Monitoring & optional rate limiting
- **Metrics:** Cloudflare Dashboard → **Workers & Pages** → `ride-strava-auth` shows request volume, errors, and CPU time.
- **Live debugging:** Run `cd workers/strava-auth && npx wrangler tail` to stream live request status codes (no secrets or request bodies are logged).
- **Rate limiting (optional):** If abusive traffic ever hits `/strava/exchange` or `/strava/refresh`, add a Cloudflare WAF rate-limiting rule in the dashboard or bind a Cloudflare Worker Rate Limiter.

### 5. Moving to a custom domain (optional)
If you later attach a custom domain (e.g. `auth.example.com`) to the Worker:
1. Add the custom domain to `ride-strava-auth` in Cloudflare.
2. Update **Authorization Callback Domain** at [strava.com/settings/api](https://www.strava.com/settings/api).
3. Update `DEFAULT_STRAVA_BROKER_URL` in `scripts/run.sh` for new releases. Existing Ride installs will continue refreshing via their saved `brokerBaseURL` as long as `ride-strava-auth.trride.workers.dev` remains active.
