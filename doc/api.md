# API

HTTP endpoints. Part 6 of the book; the full index is [README.md](README.md).

## Contents

- [Endpoints](#endpoints)
- [Errors](#errors)
- [Authentication](#authentication)

## Endpoints

| Method | Path         | Description                                                        |
| ------ | ------------ | ------------------------------------------------------------------ |
| GET    | /api/health  | `{"status": "ok", "model": ..., "models": [...], "default_model": "default"}` (liveness) |
| GET    | /api/ready   | `{"status": "ready"}` or 503 `{"status": "not_ready", ...}`         |
| POST   | /api/ask     | `{message, session_id, model?}` → `{reply, tools_used, session_id}` — `model` is an `ALLOWED_MODELS` key (ADR 0007); absent means the configured model. Requires `Authorization: Bearer <token>` when auth is on (ADR 0008) |
| POST   | /api/chat    | Streams the reply as Server-Sent Events (text/tool/error chunks); same optional `model` field as `/api/ask`; same bearer requirement, validated before the stream starts |
| GET    | /api/sessions | `{"sessions": [{"id", "updated_at"}]}` — the authenticated caller's sessions only (401 unauthenticated; dev mode lists all). The UI fetches it after login and reconciles its localStorage copy |
| DELETE | /api/sessions/{session_id} | Clears a session's history (fresh start for a bricked session); a session owned by another user is a 403 |

## Errors

Errors: invalid input (including an unknown `model` key) → 400; missing/invalid/expired token → 401; a session owned by another user → 403; auth infrastructure unreachable → 503; model/data failure → 502 with a clean message.

## Authentication

Authentication (ADR 0008): when `AUTH_ISSUER` is configured, every data endpoint requires a bearer token (OIDC JWT — Okta first, generic OIDC path); `/api/health` and `/api/ready` stay public. Sessions bind to the first writer's principal. The UI forces login (Authorization Code + PKCE) and sends the token on every call; a capability with `forward_user_token: true` forwards it to the downstream API. With `AUTH_DISABLED=true` (local dev only) the API runs open, exactly as before.
