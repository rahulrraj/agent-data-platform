# Run the stack locally in containers

This is the container path of the local run guide — the other two ways
(no containers, Kubernetes/kind) are in [`doc/run-locally.md`](../../doc/run-locally.md).

Three containers on one Docker network: the API, the UI (nginx serving
the production build), and an nginx front door that routes `/api/*` to
the API and everything else to the UI — the local equivalent of the k8s
Ingress (`deploy/k8s/base/ingress.yaml`). This is the documented form of the
setup Rahul ran on 2026-11-24: login + chat worked end to end through
it, which is the first live verification of the Okta login flow (see
`TODO.md`, "Live Okta verification").

## Contents

- [Prerequisites](#prerequisites)
- [Run it](#run-it)
- [Settings](#settings)
- [Notes](#notes)
- [What this does and does not prove](#what-this-does-and-does-not-prove)

## Prerequisites

- Docker, aws CLI v2, bash.
- An AWS SSO profile with Bedrock access (`us.anthropic.claude-sonnet-5-5`
  and `amazon.titan-embed-text-v2:0` in `us-east-1`).
- An Okta SPA app (Okta first, generic OIDC path — ADR 0008) with the
  front-door address registered as a sign-in redirect URI **and** a
  Trusted Origin (CORS). Default address: `http://localhost:8501`.
- The repo checked out (the script defaults `REPO_DIR` to the repo that
  contains it).

## Run it

```bash
export AWS_PROFILE=<your SSO profile>
export AUTH_ISSUER=https://<tenant>.oktapreview.com/oauth2/<auth-server-id>
export AUTH_AUDIENCE=api://<your api audience>
export OIDC_CLIENT_ID=<the Okta SPA app's client id>

deploy/local/run.sh build   # base images + API image + UI image
deploy/local/run.sh up      # network + 3 containers (fresh AWS creds)
deploy/local/run.sh down    # remove the containers
```

Then open `http://localhost:8501` and sign in.

## Settings

| Variable | Default | What it is |
| --- | --- | --- |
| `AWS_PROFILE` | — (required for `up`) | SSO profile; credentials are exported fresh on every `up` |
| `AWS_REGION` | `us-east-1` | Bedrock region |
| `AGENT_MODEL_PROVIDER` | `bedrock` | `ollama` / `gemini` / `bedrock` |
| `AUTH_ISSUER` | — (required) | OIDC issuer for the API (fail-closed: the API refuses to start without it); the UI renders the same value into its runtime config |
| `AUTH_AUDIENCE` | — (required) | Expected `aud` claim; same for the API and the UI |
| `OIDC_CLIENT_ID` | — (required for `up`) | Okta SPA app's client id, for the UI's runtime config (not a secret) |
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
  fresh ones. A deployed container would use an IAM role instead (the
  Lambda stack already wires one — see `deploy/terraform/README.md`).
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
- **The front door logs no query strings** (`front-door.conf`): nginx's
  default access log would record the Okta callback URL with
  `?code=...&state=...`. The custom format logs the path only.
- **The UI does not need its container.** The UI is static files; the
  container is one way to serve them. Alternatives that give the same
  login and chat: `npm run dev` (Vite proxies `/api/*` to
  `localhost:8000`), any static host (S3 + CloudFront via the Terraform
  `frontend` module), or serving `dist/` from the front door itself.
  Whatever serves it, the origin must be registered in Okta and the
  UI served from that origin needs a `config.json` with that
  deployment's values (edit `public/config.json` for dev, or render
  it from env in the container).

## What this does and does not prove

Proved by the 2026-11-24 run: live login redirect + callback, real
discovery document and JWKS-backed tokens through the composed app, the
registered redirect URI working end to end, Bedrock chat + capability
tools from inside a container, and the front-door routing pattern.

Still unverified: refresh-token issuance/rotation and silent renewal
through a real tenant, and the Function URL `NONE` + CloudFront + WAF
front-door interplay (this stack uses a local nginx front door, not
CloudFront). See `TODO.md`.
