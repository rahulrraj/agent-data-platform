# Run the stack locally in containers

Three containers on one Docker network: the API, the UI (nginx serving
the production build), and an nginx front door that routes `/api/*` to
the API and everything else to the UI — the local equivalent of the k8s
Ingress (`deploy/k8s/base/ingress.yaml`). The generic template for this
way of running a project is
[`doc/guidelines/deployment-strategies.md`](../../doc/guidelines/deployment-strategies.md)
§2; the steps below are this project's.

## Contents

- [What you need](#what-you-need)
- [First run](#first-run)
- [Everyday use](#everyday-use)
- [Trying it without Okta](#trying-it-without-okta)
- [Settings](#settings)
- [Notes](#notes)
- [Troubleshooting](#troubleshooting)

## What you need

- **Docker Desktop** — install from
  <https://www.docker.com/products/docker-desktop/> and start it.
  On a Mac that is the whole install; on Windows it needs WSL 2,
  which the installer sets up.
- **A terminal** with `bash` (macOS Terminal, or Git Bash / WSL on
  Windows).
- **The repo checked out**, and these commands run from the repo root
  (the folder containing `deploy/`).
- **Sign-in, one of two ways:**
  - An Okta SPA app (Okta first, generic OIDC path — ADR 0008), with
    `http://localhost:8501` registered as a sign-in redirect URI
    **and** a Trusted Origin (CORS). The UI sends Okta exactly that
    address — scheme, host, and port must match, no path after it.
  - Or no sign-in at all — see [Trying it without Okta](#trying-it-without-okta).
- **For the default model (Bedrock):** AWS CLI v2 — install from
  <https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html> —
  and an AWS SSO profile with Bedrock access
  (`us.anthropic.claude-sonnet-5-5` and `amazon.titan-embed-text-v2:0`
  in `us-east-1`). No profile yet? Run `aws configure sso` and follow
  the prompts (SSO start URL + region come from your AWS admin).
  An Ollama or Gemini run needs no AWS — set `AGENT_MODEL_PROVIDER`
  in `.env` (see [Settings](#settings)).

## First run

1. **Get the four values.** In Okta, open your SPA app and copy:
   `AUTH_ISSUER` is the authorization server's issuer URL
   (`https://<tenant>.oktapreview.com/oauth2/<auth-server-id>`);
   `AUTH_AUDIENCE` is the API audience (`api://...`); `OIDC_CLIENT_ID`
   is the app's client id. `AWS_PROFILE` is your SSO profile name.
2. **Save them in one file** — no exports to remember:
   ```bash
   cp deploy/local/.env.example deploy/local/.env
   ```
   Open `deploy/local/.env` in any text editor and fill in the four
   values. The file is gitignored; it never gets committed.
3. **Build the images** (first run only, a few minutes):
   ```bash
   deploy/local/run.sh build
   ```
4. **Start the stack:**
   ```bash
   deploy/local/run.sh up
   ```
5. **Open <http://localhost:8501> and sign in.** The Okta login page
   appears, then the chat UI. To check the API is up, open
   <http://localhost:8501/api/health> — it should show
   `"status": "ok"`.

## Everyday use

```bash
deploy/local/run.sh up      # start (also refreshes AWS credentials)
deploy/local/run.sh status  # show which containers are running
deploy/local/run.sh down    # stop and remove the containers
```

Re-running `up` is the normal way to recover: it removes the old
containers first, so it never complains about a taken name, and it
exports fresh AWS credentials each time. Changing a setting in `.env`
is a restart (`up` again), not a rebuild.

## Trying it without Okta

Set `AUTH_DISABLED=true` in `deploy/local/.env` and leave the three
Okta values empty. Sign-in is skipped entirely — the API and the UI
both honor it. Local testing only, never for a shared deployment:
with auth off, anyone who can reach the API can read any session.

## Settings

Every setting can go in `deploy/local/.env` (preferred) or be
exported in the terminal. A value in `.env` overrides an exported one
when both set it.

| Variable | Default | What it is |
| --- | --- | --- |
| `AWS_PROFILE` | — (required for `up`, bedrock only) | SSO profile; credentials are exported fresh on every `up` |
| `AWS_REGION` | `us-east-1` | Bedrock region |
| `AGENT_MODEL_PROVIDER` | `bedrock` | `ollama` / `gemini` / `bedrock` |
| `AUTH_ISSUER` | — (required, unless no-auth) | OIDC issuer for the API (fail-closed: the API refuses to start without it); the UI renders the same value into its runtime config |
| `AUTH_AUDIENCE` | — (required, unless no-auth) | Expected `aud` claim of the API's access token; the UI's audience stays empty (the ID token's `aud` is the client id) |
| `OIDC_CLIENT_ID` | — (required for `up`, unless no-auth) | Okta SPA app's client id, for the UI's runtime config (not a secret) |
| `AUTH_DISABLED` | `false` | `true` skips sign-in entirely (local testing only) |
| `CAPABILITIES_PATH` | `registry/capabilities.yaml` | Registry file inside the API image |
| `DATA_CONNECTIONS_FILE` | — | File whose contents become `DATA_CONNECTIONS` (service credentials — never commit it) |
| `DATA_CONNECTIONS` | — | Same, as an env var directly |
| `REPO_DIR` | the repo containing the script | Where the Dockerfiles live |
| `NETWORK` | `agent-net` | Docker network for the three containers |
| `API_IMAGE` / `UI_IMAGE` | `agent-api:local` / `agent-ui:local` | Image tags |
| `API_PORT` | `8000` | Host port for the API (also reachable via the front door) |
| `FRONT_DOOR_PORT` | `8501` | Host port for the front door — the Okta-registered address |
| `FRONT_DOOR_CONF` | `deploy/local/front-door.conf` | nginx config for the front door |

## Notes

- **Docker Hub rate limits.** The Dockerfiles pull their base images
  from ECR Public (`public.ecr.aws/...`) directly, because Docker Hub
  returns 429 on rate-limited networks. If you change a `FROM` line,
  keep the ECR Public source.
- **AWS credentials expire.** They are short-lived keys exported from
  your SSO profile. If Bedrock calls start failing, run `up` again for
  fresh ones. A deployed container would use an IAM role instead.
- **A UI settings change needs a restart, not a rebuild.** The UI
  loads its OIDC/API config at runtime from `/config.json`, rendered
  at container start from the env vars above
  (`docker-entrypoint.sh`). Change a value and re-run `run.sh up`
  (it recreates the container); the image is the same in every
  environment.
- **Capability changes need a rebuild too**: the Dockerfile copies
  `registry/` into the API image. Or mount a file and point
  `CAPABILITIES_PATH` at it, e.g. add
  `-v /path/to/registry.yaml:/app/registry/custom.yaml:ro` to the API
  `docker run` and set `CAPABILITIES_PATH=registry/custom.yaml`.
- **A build arg declared before the first `FROM` never reaches the
  build stage.** `ARG VITE_*` lines belong after `FROM`, or the UI
  bundle ships with empty settings.
- **The front door logs no query strings** (`front-door.conf`): nginx's
  default access log would record the Okta callback URL with
  `?code=...&state=...`. The custom format logs the path only.

What this setup proves (and what it does not — refresh-token rotation,
Function URL `NONE` + CloudFront + WAF) is recorded in `TODO.md`,
"Live Okta verification".

## Troubleshooting

- **`run.sh` says `set AUTH_ISSUER` (or another setting):** the value
  is missing from `deploy/local/.env` and the environment. Open the
  file and fill it in — or, to skip sign-in, set `AUTH_DISABLED=true`
  and leave the Okta values empty.
- **"Docker is not installed" / "Docker is not running":** install
  Docker Desktop (link above) and start it — the whale icon in the
  menu bar should say it is running — then try again.
- **"Image … is not built yet":** run `deploy/local/run.sh build`
  before `up`.
- **"AWS sign-in has expired":** run
  `aws sso login --profile <your profile>` and then `up` again.
- **API exits at startup with an AUTH error:** the auth config is
  fail-closed. Either `AUTH_ISSUER` + `AUTH_AUDIENCE` are unset (set
  them), or they are set to placeholders (set your tenant).
- **"Sign-in isn't configured" in the UI:** the UI's runtime config
  (`/config.json`) has no issuer/client id. Check the env on the
  `agent-ui` container (`docker inspect agent-ui`), then re-run
  `run.sh up` — no rebuild is needed, only a restart.
- **Login redirects back with an error / Okta rejects the redirect:**
  the origin is not registered in Okta, or not registered exactly
  (scheme + host + port must match `http://localhost:8501`).
- **Bedrock calls start failing:** the short-lived SSO credentials
  expired — re-run `run.sh up` for fresh ones.
- **UI shows "API offline":** the UI image serves only static files;
  `/api/*` must reach the API through the front door. Check the
  front-door routing before suspecting the API.
