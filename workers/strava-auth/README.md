# Ride Strava OAuth Broker (Cloudflare Worker)

Stateless Cloudflare Worker that enables 1-click **"Connect with Strava"** sign-in in Ride without embedding a Strava `client_secret` in the macOS app binary.

- **Zero storage / zero database:** holds no user tokens, athlete records, or ride data.
- **Direct uploads:** Ride uploads `.fit` files and polls upload status directly from the user's Mac to Strava (`https://www.strava.com/api/v3/uploads`). This Worker only handles the OAuth callback bounce and token exchange/refresh.

## Routes

| Method & Path | Purpose |
| --- | --- |
| `GET /` | `302` redirect to `https://github.com/mhcoffin/ride` |
| `GET /strava/callback` | Reads only `code`, `error`, `state`, and `scope` and `302`-redirects to `ride://strava-callback?...` |
| `POST /strava/exchange` | Exchanges `{ "code": "..." }` with Strava (`grant_type=authorization_code`) using Worker secrets |
| `POST /strava/refresh` | Refreshes `{ "refresh_token": "..." }` with Strava (`grant_type=refresh_token`) using Worker secrets |

## Local Tests

Requires Node 20+ (uses the built-in `node:test` runner, no `npm install` needed):

```bash
cd workers/strava-auth
npm test
```

## Setup & Deploy

1. **Create a Strava API app** at [strava.com/settings/api](https://www.strava.com/settings/api):
   - Set **Authorization Callback Domain** to your Worker hostname (for example `ride-strava-auth.<your-subdomain>.workers.dev`).
   - Note your numeric **Client ID** and your **Client Secret**.
   - Note: newly created Strava API apps start with a 1-athlete capacity limit (only your own account can connect) until you submit Strava's developer review / athlete-capacity increase request.

2. **Configure `wrangler.toml`:**
   - Set `STRAVA_CLIENT_ID = "<your-client-id>"` under `[vars]` in `workers/strava-auth/wrangler.toml`.
   - Never put `STRAVA_CLIENT_SECRET` in `wrangler.toml` or commit it to git.
   - For local `npm run dev` testing, put `STRAVA_CLIENT_SECRET=...` in `workers/strava-auth/.dev.vars` (gitignored).

3. **Deploy to Cloudflare Workers & set the secret:**
   ```bash
   cd workers/strava-auth
   npx wrangler login
   npx wrangler deploy
   npx wrangler secret put STRAVA_CLIENT_SECRET
   ```
   Copy the deployed Worker URL (`https://ride-strava-auth.<your-subdomain>.workers.dev`) and confirm it matches your Strava app's **Authorization Callback Domain**.

4. **Wire into Ride:**
   - Pass the public Client ID and Worker base URL when building/bundling Ride:
     ```bash
     RIDE_STRAVA_CLIENT_ID="<your-client-id>" \
     RIDE_STRAVA_BROKER_URL="https://ride-strava-auth.<your-subdomain>.workers.dev" \
     ./scripts/run.sh --build-only
     ```
   - Or set the defaults in `scripts/run.sh` (`DEFAULT_STRAVA_CLIENT_ID` and `DEFAULT_STRAVA_BROKER_URL`) once deployed so every local and release build includes 1-click Strava sign-in automatically.
