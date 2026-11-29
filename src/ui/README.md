# Agent UI

React chat interface for the Agent API — ChatGPT-style layout, Claude-style
warmth, Gemini-style accents. Streams replies token-by-token over `/api/chat`
(SSE) and shows tool usage inline.

## Contents

- [Run it](#run-it)
- [Authentication (ADR 0008)](#authentication-adr-0008)
- [Deployment: the UI image needs an `/api` route in front of it](#deployment-the-ui-image-needs-an-api-route-in-front-of-it)
- [Local vs server history (M-28)](#local-vs-server-history-m-28)
- [What it does](#what-it-does)
- [Tests](#tests)
- [Layout](#layout)

## Run it

```bash
# terminal 1 — the API (from the repo root)
python -m agent_api.main        # http://localhost:8000

# terminal 2 — the UI
cd src/ui
npm install
npm run dev                     # http://localhost:5173
```

Vite proxies `/api/*` to `localhost:8000` in dev, so no CORS setup is needed.
The UI loads its OIDC/API config at runtime from `/config.json`
(`public/config.json` in dev — edit it with your tenant values before
`npm run dev`); nothing is baked in at build time, so one image works
in every environment.

## Authentication (ADR 0008)

The UI forces sign-in through a generic OIDC provider (Okta first;
no provider-specific code — the provider is only configuration).
There is no anonymous mode: with no valid token the app shows only
the login screen and makes no API calls, and every API call carries
`Authorization: Bearer <token>` (including health/ready).

Runtime config (`config.json`, loaded at startup — see
`src/config.js`). In containers it is rendered at startup by
`docker-entrypoint.sh` from env; in dev, edit `public/config.json`;
on Lambda the deploy workflow writes it. Changing a value needs a
restart, never a rebuild:

| Field | Required | Meaning |
|---|---|---|
| `issuer` | yes | Issuer base URL, e.g. `https://example.okta.com` |
| `clientId` | yes | The OIDC client id registered for this UI |
| `audience` | no | Expected `aud` claim; defaults to the client id |
| `apiUrl` | no | API origin; empty means relative `/api/*` against the UI's own origin |
| `authDisabled` | no | Dev-only no-auth shortcut (see below) |

The redirect URI is always `window.location.origin` — register that
exact origin as an allowed redirect URI at the provider. A
production build without an issuer/client id refuses to render the
app (a visible "Sign-in isn't configured" screen) rather than
running open.

Flow: Authorization Code + PKCE (S256), `state` + `nonce` checked,
discovery via `{issuer}/.well-known/openid-configuration`, one code
exchange, then the callback query string is stripped from the
address bar. The `id_token`'s iss/aud/exp/nonce/sub claims are
checked before anything is stored; signature verification is the
backend API's job. Tokens live in `sessionStorage` only — never
`localStorage`, never logged, never in a URL. When the access token
nears expiry and the provider issued a refresh token, it is renewed
silently with the refresh grant; if renewal fails, or no refresh
token was issued, the session ends and the user signs in again. A
401 from any API call drops the tokens and returns to the login
screen.

Test/dev only: `authDisabled: true` in `config.json` bypasses the
gate. It is rendered by the deployment that serves the file (the
container entrypoint from `AUTH_DISABLED`, local dev by editing
`public/config.json`); a build cannot turn it on. See `src/auth.js`
and `src/auth.test.js` — all verification uses mocked fetch against
fake endpoints; no live provider calls and no real credentials
anywhere in the repo.

## Deployment: the UI image needs an `/api` route in front of it

The nginx image serves only the static bundle — `nginx.conf` has no
`/api` location (M-31, documented rather than proxied: a template-driven
`/api` proxy could not be verified here, since no docker/nginx runtime
was available to run the image, so an untested proxy was not shipped).
Deploy it only in one of these two shapes:

1. **Behind an `/api`-routing front door** (the supported shape): the k8s
   Ingress in `deploy/k8s/base/ingress.yaml` routes `/api/*` to the API and
   everything else to the UI, or a CloudFront distribution with an
   `/api/*` behavior pointing at the API origin. The bundle then uses
   relative `/api/*` URLs.
2. **With `apiUrl` in `config.json`** (direct API origin; CORS must allow
   the UI origin, since the API's default CORS is wide open — see the
   main README's deployment notes).

Running the image standalone with `apiUrl` unset does not work:
`/api/health` falls through to `index.html` (HTTP 200, HTML), the UI's
`res.json()` throws, and the user sees a generic "API offline" banner.

## Local vs server history (M-28)

- Conversations are persisted in the browser's localStorage (validated
  on load, capped at 100 messages per conversation / 50 conversations;
  a quota failure shows a "Storage full" warning instead of silently
  losing turns).
- Each conversation's `session_id` is a `crypto.randomUUID()` sent on
  every `/api/chat` call. Health (`/api/health`) and readiness
  (`/api/ready`) calls carry no `session_id` — they are sessionless
  probes, not conversation calls.
- **Local delete ≠ server delete.** Deleting a conversation here only
  removes the local copy; the server keeps its copy under that
  `session_id`. The server side is no longer unreachable from the UI:
  `GET /api/sessions` lists the caller's sessions, and once per login
  the UI reconciles its local copy against that list — a local session
  the server does not list is dropped from view (and, via the save
  effect, from storage). Clearing localStorage still loses the local
  view (the reconcile only drops, it never pulls server history back
  into the browser), and restarting a memory-store server still leaves
  the local copies diverged until the next login's reconcile drops
  them — with no warning either way.
- Deferred (not implementable from the UI alone): warning when a locally
  restored session predates the current server process. No existing
  endpoint reveals server start time or process identity —
  `/api/health` returns only `{status, model}` and `/api/ready` only
  `{status, failing}` — so the UI cannot detect a restart. That warning
  needs a server-side change (e.g. a process/boot id on `/api/health`),
  which is outside the UI's scope.

## What it does

- Sidebar with conversation history (persisted to localStorage), new chat,
  delete, per-conversation `session_id`s sent to the API.
- Token streaming with a blinking cursor, tool-use pills
  ("Using calculate…" → "Used calculate"), stop button (Esc), Enter to send.
- Model pill in the header from `GET /api/health`
  (e.g. `qwen2.5:1.5b · strands/ollama`); light/dark theme toggle.
- Minimal markdown: code blocks with copy button, inline code, bold/italic,
  lists. No markdown dependency.
- Offline banner when the API isn't reachable; liveness + readiness are
  re-checked every 30s, on window focus, and after a send failure, and
  sending is disabled while `/api/ready` reports not-ready. The sidebar
  distinguishes "Checking API…" from "API offline".
- Truncated streams (EOF without `[DONE]`) and mid-stream errors keep
  the partial answer and its tool pills, with an error banner and a
  Retry button, instead of replacing the answer with the error text.
- Auto-scroll only while you are already near the bottom; otherwise a
  "Jump to latest" button appears.

## Tests

```bash
npm test   # vitest: markdown renderer + SSE client + session storage + OIDC auth
```

## Layout

```text
ui/
  package.json          react 18 + vite (no UI framework, hand-rolled CSS)
  vite.config.js        dev server + /api proxy
  index.html
  Dockerfile            build + nginx-unprivileged; no build args —
                        config comes from /config.json at runtime
  docker-entrypoint.sh  renders config.json from container env, then nginx
  nginx.conf            SPA fallback; /config.json served no-store
  public/
    config.json         shipped empty defaults (dev edits this file)
  src/
    main.jsx            React root
    App.jsx             sessions, streaming state, theme, layout, auth gate
    api.js              getHealth/getReadiness + SSE streamChat()
    auth.js             generic OIDC (PKCE, discovery, callback, renewal);
                        the only module that touches tokens/sessionStorage
    config.js           runtime config: load /config.json, cache, normalize
    sessions.js         localStorage validation, pruning, quota-safe save
    markdown.jsx        tiny markdown renderer
    components/
      Sidebar.jsx       conversation list
      Message.jsx       user/assistant messages, welcome screen
      LoginScreen.jsx   pre-authentication login gate (ADR 0008)
      Composer.jsx      autogrowing input, send/stop
      icons.jsx         inline SVGs
    styles.css          all styling, CSS variables for theming
```
