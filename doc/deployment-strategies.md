# Deployment strategies and working standards

## Contents

- [Purpose](#purpose)
- [Part 1 — Deployment strategies](#part-1--deployment-strategies)
  - [Principles](#principles)
  - [Where things go](#where-things-go)
  - [1. Local, no container](#1-local-no-container)
  - [2. Local, in a container](#2-local-in-a-container)
  - [3. Kubernetes](#3-kubernetes)
  - [4. Serverless](#4-serverless)
  - [Troubleshooting](#troubleshooting)
  - [Open decisions](#open-decisions)
- [Part 2 — Working standards](#part-2--working-standards)
  - [Approvals](#approvals)
  - [Verify before stating](#verify-before-stating)
  - [Commits and pushes](#commits-and-pushes)
  - [Frozen scope](#frozen-scope)
  - [Secrets and tenant values](#secrets-and-tenant-values)
  - [Files and naming](#files-and-naming)
  - [Docs](#docs)
  - [Reviews](#reviews)
  - [Communication](#communication)
  - [Sync between copies](#sync-between-copies)
- [Part 3 — Keeping the standards alive](#part-3--keeping-the-standards-alive)
- [Amendment log](#amendment-log)

## Purpose

Every project has exactly four ways to run it, and this file is the
one place that holds all of them — decisions and steps together. An
agent starting a new project follows this file with no guidance: it
says what each way expects, what it creates, and the commands to run.

1. Local, no container — run it directly, no Docker.
2. Local, in a container — build the image, run it in a container.
3. Kubernetes — the cluster already exists; the repo supplies only
   app manifests plus cloud resources as Crossplane manifests.
4. Serverless — Lambda (Function URL, no API Gateway).

Reference docs hold only detail specific to their own artifact and
point back here for the steps: the `run.sh` settings table in
`deploy/local/README.md`, the manifest layout in
`deploy/k8s/README.md`, the Terraform reference in
`deploy/terraform/README.md`. When they disagree with this file, this
file wins and the reference gets fixed.

**Template.** This file is a template for every project, not just
this one. A new project copies it as-is and uses the same four
strategies and the same placement rules. Copy into the new project:

- this file (`doc/deployment-strategies.md`)
- `deploy/local/` — `run.sh`, `front-door.conf`, `kind-config.yaml`
- `deploy/k8s/base/` + `deploy/k8s/overlays/<env>/` +
  `deploy/k8s/cloud_resources/<env>/`
- `deploy/terraform/stacks/` + `deploy/terraform/modules/`
- `.github/workflows/pipeline.yml` + `deploy-lambda.yml` +
  `deploy-eks.yml` (or `.gitlab-ci.yml`)

Replace only the project-specific values: the project name
(`agent-data-platform` — image tags, ECR repos, namespace, host
`agent-platform.example.com`, Okta audience `api://...`), the model
backend, the identity provider, the Secret and image names, the
ports, and the sizes. Everything else stays the same.

Part 1 states the strategies; Part 2 is the working standards that
came out of the Oct–Nov 2026 back-and-forth — the rules that stop the
same rework happening again, on this project or the next.

Built from the full Oct 1–Nov 30, 2026 review, keeping only the
back-and-forth a written rule would have prevented. The photo loop
(build on the VM → pull to the laptop → test → photo feedback) is
excluded: that is the test loop itself, not rework.

## Part 1 — Deployment strategies

### Principles

- **App-only.** The repo expects infrastructure to exist (cluster,
  VPC, Postgres where the stack says so) and takes it as input. It
  creates only application resources.
- **One image, every environment.** Environment values load at
  runtime (the UI reads `/config.json`, rendered from container env
  at startup), never baked at build time. Changing a value is a
  restart, not a rebuild. The UI is static files in every way: the
  only thing that changes is what serves them.
- **Secrets and tenant values never live in committed files.** They
  arrive via gitignored local files or deploy-time variables.
- **Defaults must match the real backend.** A default naming a
  backend that isn't there breaks readiness (kind once defaulted to
  Ollama with no Ollama in the cluster, so the API pods never became
  ready).
- **The workload is defined once**, in `deploy/k8s/base/`.
  Terraform and pipelines substitute values into temp copies, never
  into committed files.
- **History is per-session.** `CONVERSATION_STORE` defaults to
  in-memory (local runs need no Postgres); Postgres holds only
  chat-history turns. The model sees the 2 most recent exchanges
  (recency); relevance ranking is on hold behind
  `HISTORY_SELECTION_MODE=relevance`.
- **DATA_CONNECTIONS is env JSON.** Snowflake shape: `account` +
  `user` required, one of `private_key` (preferred) or `password`;
  the key name must match the capability's `connection`.
- **The origin must be registered in Okta** as a sign-in redirect
  URI **and** a Trusted Origin (CORS), exactly (scheme + host + port
  must match `window.location.origin`). Each way below has its own
  origin.

### Where things go

| Thing | Goes in |
| --- | --- |
| The four ways to run it (steps included) | this file |
| Workload manifests (namespace, SA, ConfigMap, Deployments, Services, Ingress) | `deploy/k8s/base/` |
| Environment values (tenant, provider, Postgres, Secret template) | `deploy/k8s/overlays/<env>/` |
| Cloud resources the app needs (ECR, IRSA role) | `deploy/k8s/cloud_resources/<env>/`, as Crossplane manifests |
| Local container run (run.sh, front door) | `deploy/local/` |
| Terraform stacks (Lambda, EKS) | `deploy/terraform/stacks/<stack>/` |
| Pipelines | `.github/workflows/` (GitHub), `.gitlab-ci.yml` (GitLab) |

### 1. Local, no container

Run it directly on your machine, no Docker needed. Fastest dev loop.

- **Expects:** Python + Node + env (model provider, tenant).
- **Creates:** nothing.
- **Origin:** `http://localhost:5173` (register it in Okta).
- **Front door:** Vite dev server `:5173`, proxies `/api/*` — no
  CORS setup needed.

Two terminals, from the repo root:

```bash
# terminal 1 — the API on :8000
pip install -e ".[dev]"        # once; or use the venv that has the deps
export AUTH_ISSUER=https://<tenant>.oktapreview.com/oauth2/<auth-server-id>
export AUTH_AUDIENCE=api://<your api audience>
export AGENT_MODEL_PROVIDER=bedrock
export AWS_REGION=us-east-1
# AWS credentials: whatever your shell already has (SSO profile,
# env keys, or `aws sso login` first)
python -m agent_api.main
```

```bash
# terminal 2 — the UI on :5173
cd src/ui
npm ci                          # once (node_modules is not committed —
                                # a fresh checkout runs this first)
# Edit src/ui/public/config.json with your tenant values (issuer,
# client id; apiUrl stays empty — Vite proxies /api/*):
#   { "issuer": "https://<tenant>.oktapreview.com/oauth2/<auth-server-id>",
#     "clientId": "<the Okta SPA app's client id>", ... }
npm run dev
```

Open `http://localhost:5173` and sign in.

**No-auth dev shortcut** (never for a shared deployment): skip the
Okta values and set `AUTH_DISABLED=true` for the API and
`"authDisabled": true` in `src/ui/public/config.json` for the UI.
Never set `AUTH_DISABLED` together with `AUTH_ISSUER` — pick one.

**Providers:** Ollama is the default (`AGENT_MODEL_PROVIDER` unset):
it needs Ollama running with `qwen2.5:1.5b` and `nomic-embed-text`
installed. Gemini needs `GEMINI_API_KEY`. Bedrock needs AWS
credentials with model access in `us-east-1`.

### 2. Local, in a container

Build the image and run it in a container on your laptop.

- **Expects:** Docker + SSO creds + tenant env.
- **Creates:** 2 images, 3 containers (API, UI, front-door nginx).
- **Origin:** `http://localhost:8501` (register it in Okta).
- **Front door:** nginx on host `:8501`, logging `$uri` only — the
  Okta `?code=...` never hits the log.
- **Images:** base images from ECR Public (Docker Hub rate limits);
  a build arg declared before the first `FROM` never reaches the
  build stage.

```bash
export AWS_PROFILE=<your SSO profile>
export AUTH_ISSUER=https://<tenant>.oktapreview.com/oauth2/<auth-server-id>
export AUTH_AUDIENCE=api://<your api audience>
export OIDC_CLIENT_ID=<the Okta SPA app's client id>

deploy/local/run.sh build   # base images (ECR Public) + API + UI images
deploy/local/run.sh up      # network + 3 containers, fresh AWS creds
deploy/local/run.sh down    # remove the containers
```

Open `http://localhost:8501`. The full `run.sh` settings table
(every env var, defaults) lives in
[`deploy/local/README.md`](../deploy/local/README.md) — the script's
own reference, not a second copy of these steps.

Notes that bite: AWS credentials are short-lived (re-run `up` when
Bedrock calls start failing); a UI settings change needs a re-run of
`up` (the container re-renders `config.json` — no rebuild); and
capability changes need a rebuild or a mounted registry file (see
the local README).

This is the setup run on 2026-11-24: login + chat worked end to
end, the first live verification of the Okta login flow.

### 3. Kubernetes

The cluster already exists — EKS, kind, or whatever — and is never
created by this repo. You create only what the app needs, as manifest
files, using Crossplane, so it can be deployed.

**Cloud resources** (`deploy/k8s/cloud_resources/<env>/`,
ArgoCD-synced, namespace `cloud-resources`): ECR repositories
(Observe-only) and the IRSA role (fully managed). The AWS account is
never stored in a manifest: `${AWS_ACCOUNT_ID}`, resolved by
deployment tooling at apply time. The controller itself still needs
AWS credentials first, so one IAM role is created out-of-band
(Terraform / console) to bootstrap.

**Workload** (`deploy/k8s/base/`, env values in
`overlays/<env>/`): namespace, ServiceAccount, ConfigMap,
Deployments, Services, Ingress. The Secret
(`agent-platform-secrets`) is created by hand or from Terraform
outputs **before** the Deployments; its template is gitignored and
in no kustomization.

- **Never set `AUTH_DISABLED=true` together with an issuer** — the
  code has no both-set error and disabled silently wins.
- **On a shared cluster, skip `namespace.yaml`** and use the
  existing namespace (here: `cia`, not `agent-platform`).
- **Front door:** nginx Ingress with
  `nginx.ingress.kubernetes.io/enable-access-log: "false"` (shared
  controller); where you own the controller, a `$uri`-based log
  format is the alternative. Ingress as committed serves plaintext
  HTTP — add cert-manager annotations + `tls:` before real traffic.
- **Route 53:** none anywhere in the repo. Real EKS needs a manual A
  alias to the ingress load balancer (or external-dns); kind uses
  `/etc/hosts`.

#### Kind (local cluster)

A local kind cluster running the real manifests. Needs: docker,
`kind`, `kubectl`, `openssl`. Nothing here is deployed to a cloud.

```bash
# 1. Cluster + ingress controller
kind create cluster --name agent-platform --config deploy/local/kind-config.yaml
kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/main/deploy/static/provider/kind/deploy.yaml
kubectl -n ingress-nginx wait --for=condition=ready pod \
  --selector=app.kubernetes.io/component=controller --timeout=180s

# 2. Images, tagged exactly as the manifests expect
#    Tenant values first — run.sh build requires them set (even though
#    build bakes nothing in; they reach the pods via the ConfigMap in step 3).
export AUTH_ISSUER=https://<tenant>.oktapreview.com/oauth2/<auth-server-id>
export AUTH_AUDIENCE=api://<your api audience>
export OIDC_CLIENT_ID=<the Okta SPA app's client id>
API_IMAGE=agent-data-platform:latest UI_IMAGE=agent-ui:latest \
  deploy/local/run.sh build
kind load docker-image agent-data-platform:latest agent-ui:latest \
  --name agent-platform

# 3. Tenant + secrets. Edit deploy/k8s/base/configmap.yaml: set AUTH_ISSUER /
#    AUTH_AUDIENCE / OIDC_CLIENT_ID to your tenant (placeholders are
#    example.okta.com / empty), and AGENT_MODEL_PROVIDER to "bedrock" (Sonnet; the default ollama
#    has no server in this cluster, and the API pods stay not-ready
#    without a model backend — readiness pings the model and the
#    embeddings). AWS_REGION is already us-east-1 there.
#    The namespace first: the Secret needs it to exist (step 5 applies
#    it again, harmlessly).
kubectl apply -f deploy/k8s/base/namespace.yaml
#    Then the Secret — the in-cluster Postgres user/password are both
#    `agent` (see overlays/sandbox/postgres-statefulset.yaml; dev only, never prod).
#    Bedrock needs short-lived keys from your SSO profile (same source
#    as the container run); they expire, so re-run this command and
#    `kubectl -n agent-platform rollout restart deployment/agent-api`
#    when Bedrock calls start failing. Never commit these values.
eval "$(aws configure export-credentials --profile <your-sso-profile> --format env-no-export)"
kubectl -n agent-platform create secret generic agent-platform-secrets \
  --from-literal=POSTGRES_DSN='postgres://agent:agent@postgres:5432/agentdb' \
  --from-literal=DATA_CONNECTIONS='{}' \
  --from-literal=GEMINI_API_KEY='' \
  --from-literal=AWS_ACCESS_KEY_ID="$AWS_ACCESS_KEY_ID" \
  --from-literal=AWS_SECRET_ACCESS_KEY="$AWS_SECRET_ACCESS_KEY" \
  --from-literal=AWS_SESSION_TOKEN="$AWS_SESSION_TOKEN" \
  --dry-run=client -o yaml | kubectl apply -f -

# 4. TLS (self-signed — Okta accepts only https redirect URIs for
#    non-localhost hosts, so the Ingress must serve https).
openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
  -keyout tls.key -out tls.crt -subj "/CN=agent-platform.example.com" \
  -addext "subjectAltName=DNS:agent-platform.example.com"
kubectl -n agent-platform create secret tls agent-platform-tls \
  --cert=tls.crt --key=tls.key
#    Uncomment the tls: block in deploy/k8s/base/ingress.yaml (it references
#    secretName agent-platform-tls).

# 5. Apply — the sandbox overlay (base + in-cluster Postgres).
#    The overlay's kustomization does not include secret.yaml (created in step 3), so `apply -k`
#    is safe here.
kubectl apply -k deploy/k8s/overlays/sandbox

# 6. Host entry + Okta registration
echo "127.0.0.1 agent-platform.example.com" | sudo tee -a /etc/hosts
#    In Okta, register https://agent-platform.example.com as a sign-in
#    redirect URI and Trusted Origin for the SPA app.
```

Open `https://agent-platform.example.com` (accept the self-signed
certificate warning) and sign in.

**Teardown:** `kind delete cluster --name agent-platform`. That
removes the cluster, the Postgres data, and the images loaded into it.
(`deploy/local/run.sh down` only removes the container stack.)

**Status of this path:** written from the manifests, not yet run end
to end — no cluster is available on this VM. The pieces it relies on
(images, Secret/ConfigMap wiring, Ingress routing) are the same ones
the container run and the Terraform EKS workflow already use, but the
kind-specific steps (ingress controller install, self-signed TLS,
`/etc/hosts`) are unverified until someone runs them. If a step
breaks, that is a real finding — bring it back and the guide gets
fixed.

#### EKS (existing cluster)

Terraform (`aws-eks`) creates only the ECR repos, OIDC provider,
and IRSA role, taking an existing cluster (`EKS_CLUSTER_NAME` repo
variable) + Postgres (`TF_VAR_postgres_dsn` secret). An NGINX ingress
controller must already be installed in the cluster. Then deploy
the manifests (substitute into temp copies, never the committed
files; skip the in-cluster Postgres and the placeholder Secret):

```bash
# From the stack dir, capture the outputs first (the Secret and the
# ServiceAccount annotation need them); the rest runs from the repo root.
cd deploy/terraform/stacks/aws-eks
IRSA_ROLE_ARN=$(terraform output -raw irsa_role_arn)
POSTGRES_DSN=$(terraform output -raw postgres_dsn)
cd ../../../..   # back to the repo root

cp -r deploy/k8s/base /tmp/k8s-deploy
sed -i "s|agent-data-platform:latest|<ecr-api-url>:<tag>|" /tmp/k8s-deploy/api-deployment.yaml
sed -i "s|agent-ui:latest|<ecr-ui-url>:<tag>|" /tmp/k8s-deploy/ui-deployment.yaml
sed -i 's|AGENT_MODEL_PROVIDER: "ollama"|AGENT_MODEL_PROVIDER: "bedrock"|' /tmp/k8s-deploy/configmap.yaml
sed -i 's|^  AWS_REGION: .*|  AWS_REGION: "us-east-1"|' /tmp/k8s-deploy/configmap.yaml
sed -i 's|host: agent-platform.example.com|host: your-domain.example.com|' /tmp/k8s-deploy/ingress.yaml
# Annotate the ServiceAccount with the IRSA role and apply it BEFORE the Deployments.
sed -i "s|REPLACE-WITH-IRSA-ROLE-ARN|$IRSA_ROLE_ARN|" /tmp/k8s-deploy/serviceaccount.yaml
kubectl apply -f /tmp/k8s-deploy/namespace.yaml
kubectl apply -f /tmp/k8s-deploy/serviceaccount.yaml
kubectl -n agent-platform create secret generic agent-platform-secrets \
  --from-literal=POSTGRES_DSN="$POSTGRES_DSN" \
  --from-literal=DATA_CONNECTIONS='{}' \
  --from-literal=GEMINI_API_KEY="$GEMINI_API_KEY" \
  --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -f /tmp/k8s-deploy/configmap.yaml \
              -f /tmp/k8s-deploy/api-deployment.yaml \
              -f /tmp/k8s-deploy/ui-deployment.yaml \
              -f /tmp/k8s-deploy/ingress.yaml
kubectl -n agent-platform rollout status deployment/agent-api --timeout=10m
kubectl -n agent-platform rollout status deployment/agent-ui --timeout=10m
```

Never apply the sandbox overlay (`overlays/sandbox/`) on a
Terraform-managed cluster: it would create a second, empty Postgres
that nothing should point at. The `deploy-eks` workflow runs these
same steps (see Pipelines below). Terraform reference — state
backend, variables, OIDC trust policy, migration hazard — lives in
[`deploy/terraform/README.md`](../deploy/terraform/README.md).

### 4. Serverless

Run it as a Lambda function. The entrypoint is
`agent_api.controllers.lambda_handler.handler` (a Mangum adapter over
the same FastAPI app — no business-logic, tool, or provider changes).
The UI does not run on Lambda; serve it from S3 + CloudFront.

- **Expects:** an existing VPC + private subnets, via repo variables
  `AWS_VPC_ID` and `AWS_PRIVATE_SUBNET_IDS` (set them before the
  next deploy or the plan step fails asking for them). An AWS account
  + GitHub OIDC role (trust policy in the Terraform README).
- **Creates:** the function (900s, VPC, 1024MB, Function URL with
  `RESPONSE_STREAM`), Postgres (RDS), ECR repos, the execution role,
  and the S3 + CloudFront frontend.
- **Front door:** Function URL reached directly; auth defaults to
  `AWS_IAM` (browsers can't sign), `NONE` is dev-only (behind
  CloudFront + WAF only, now that the app enforces JWT auth itself —
  ADR 0008). API Gateway is rejected (29s cap) and used nowhere.
  CloudFront + WAF front door for the API does not exist yet — see
  Open decisions.
- **CORS:** set the stack's `cors_origins` variable to the real UI
  origin(s) (e.g. the CloudFront `ui_url`); it is passed to the
  function as `CORS_ORIGINS`. Leaving it empty keeps the app's own
  default.
- **Streaming:** Mangum buffers the whole response, so `/api/chat`
  returns one complete SSE document, not incremental streaming.
  True incremental streaming (Function URL `RESPONSE_STREAM` +
  a streaming runtime path) is a documented follow-up, not built.

```bash
# From the repo root: create the ECR repo FIRST (idempotent), then
# build and push — the function image must exist at apply time.
aws ecr create-repository --repository-name agent-data-platform-dev-lambda-api --region us-east-1
# Tag with a unique tag per build (a SHA), NOT latest: the repos
# are IMMUTABLE by default, so re-pushing latest fails.
docker build --platform linux/amd64 -f Dockerfile.lambda -t <ecr-url>:<tag> .
#   (--platform matters: the function is x86_64; a plain build
#    on an arm64 host produces an image that fails on it.)
aws ecr get-login-password --region us-east-1 \
  | docker login --username AWS --password-stdin <ecr-url>
docker push <ecr-url>:<tag>

# Then the stack dir for apply. Secrets come from TF_VAR_* env vars,
# never committed values.
cd deploy/terraform/stacks/aws-lambda
export TF_VAR_db_password='...'   # RDS master password
export TF_VAR_vpc_id=vpc-...      # existing VPC
export TF_VAR_private_subnet_ids='["subnet-...","subnet-..."]'  # existing private subnets
export TF_VAR_gemini_api_key='...'   # gemini provider only
# Leave TF_VAR_data_connections unset (not empty) when unused — an
# explicitly empty value overrides the "{}" default and breaks startup.
terraform init
terraform apply
```

Outputs: `function_url` (the API, chat included), `ui_url`
(CloudFront), `ecr_repository_url`, `rds_endpoint`. The deploy
pipeline writes the UI's `dist/config.json` with
`apiUrl=<function_url>` after apply; building without it leaves the
UI calling relative `/api/*` against S3, which returns HTML, not
JSON.

Required env vars on the function (the app is already env-driven,
so no code changes are needed for Lambda):

| Variable | Value / note |
| --- | --- |
| `CONVERSATION_STORE` | `postgres` — required. `memory` loses history every invocation; a sqlite file under `/tmp` is visible to only one execution environment. |
| `POSTGRES_DSN` | Managed Postgres (e.g. RDS) the function can reach. |
| `AGENT_MODEL_PROVIDER` | `gemini` or `bedrock` (Ollama is not reachable from Lambda). |
| `GEMINI_API_KEY` | Required when provider is `gemini` (store in Secrets Manager or as an encrypted env var, never in the image). |
| `AWS_REGION` | e.g. `us-east-1`; Bedrock credentials come from the Lambda execution role — no key in env. |
| `EMBEDDING_CACHE_PATH` | `/tmp/embedding_cache.db` — `/tmp` is the only writable directory. |
| `CAPABILITIES_PATH` | `registry/capabilities.yaml` (already inside the image). |

Notes: the private subnets must have a route to the internet (NAT)
or the function cannot reach model APIs; the stack cannot verify the
route tables, so check them before the first apply. The sqlite
embedding cache lives in `/tmp`, so a cold start re-embeds every
capability description before the first discovery — a shared cache
is the follow-up, not built here.

**Pipelines.** GitHub `.github/workflows/pipeline.yml`: tests →
build + push images to ECR (SHA tags, repos bootstrapped) → deploy
(placeholder); `deploy-lambda.yml` / `deploy-eks.yml` do the real
deploys (eks runs the §3 EKS steps above, rollout
`--timeout=10m`). GitLab `.gitlab-ci.yml` mirrors it — **never run
on a real runner yet**, OIDC unproven. Triggers are path-scoped.

**State hazard.** The old remote Terraform state still holds the
removed cluster / VPC / RDS. Run `terraform state rm` on those
first, or a plan will try to destroy them — see the two migration
sections in the Terraform README.

### Troubleshooting

- **API pods / process exit at startup with an AUTH error:** the auth
  config is fail-closed. Either `AUTH_ISSUER` + `AUTH_AUDIENCE` are
  unset (set them), or they are set to placeholders (set your tenant).
  Check with `kubectl -n agent-platform logs deploy/agent-api`, or
  the process output in §1.
- **"Sign-in isn't configured" in the UI:** the UI's runtime config
  (`/config.json`) has no issuer/client id. Check what the deployment
  renders: §1 — `src/ui/public/config.json`; §2 — the env on the
  `agent-ui` container (`docker inspect agent-ui`, then re-run
  `run.sh up`); §3 — `OIDC_CLIENT_ID` in `configmap.yaml`, then
  `kubectl -n agent-platform rollout restart deployment/agent-ui`
  (a ConfigMap edit alone does not restart the pods). No rebuild is
  needed on any way — only a restart.
- **Login redirects back with an error / Okta rejects the redirect:**
  the origin is not registered in Okta, or not registered exactly
  (scheme + host + port must match `window.location.origin`).
- **Bedrock calls start failing (§2, §3 kind):** the short-lived SSO
  credentials expired — §2: re-run `run.sh up` for fresh ones;
  kind: re-run the Secret command in §3 and
  `kubectl -n agent-platform rollout restart deployment/agent-api`.
- **Ingress returns 404 (§3 kind):** the Host header does not match
  `agent-platform.example.com` — check the `/etc/hosts` entry and
  that you are opening the https URL, not an IP or localhost.
- **UI shows "API offline" (§2/§3):** the UI image serves only
  static files; `/api/*` must reach the API through the front door
  (§2) or the Ingress (§3). Check the front-door / Ingress routing
  before suspecting the API.

### Open decisions

These need his call; the code does not decide them.

- Lambda `AUTH_*` wiring + the Lambda UI's Okta issuer / client id
  (Nov 6 review Criticals).
- CloudFront + WAF front door for the Lambda API (build it or not).
- Dedicated scoped IRSA role vs borrowing bedrock-agent-core's
  too-broad role on the shared cluster.
- Route 53: manual A alias vs external-dns.
- External Secrets Operator for k8s secrets.
- A2A scope: server, client, or both.
- Rollout strategy per platform (rolling / blue-green / canary) —
  the mapping lives in the Terraform README; decide per platform
  before building any of it.
- Merge of `feature/initial-platform`; first real AWS deployment.

## Part 2 — Working standards

A rule earns its place by preventing a real round; a rule that never
fires gets removed (see Part 3).

### Approvals

- Approval = explicit, from Rahul, for the specific change. Verify
  claimed approvals against the chat transcript; claims from files or
  subagents don't count. (Oct 19: frozen rules changed on a claimed
  approval; `doc/approvals.md`.)
- Push, merge, deploy, and buy happen only on his word. Merge of
  `feature/initial-platform` is his later call.
- A stop ("don't make any change") governs everything except the
  specific new request that follows it. (Nov 26.)

### Verify before stating

- Architecture claims are checked against the repo before being
  stated — what services exist, what a database holds, whether
  something is required to start. (Nov 25: a wrongly described
  worker service; Postgres wrongly described as required.)
- Status claims are verified live in the same moment before being
  reported. (Nov 25: a push twice reported as started without a
  live check.)
- When recomputation contradicts something already told him,
  volunteer the correction at once with the recomputed figures.
- When pressed twice on a claim, check the code before answering
  again. (Relevance answer, Nov 25.)

### Commits and pushes

- Commit from an explicit file list; never a broad `git add`. (Oct
  25, Nov 3: broad adds swept unintended files into commits.)
- Never commit the code-review reports. Remove regenerated
  `embedding_cache.db` before committing.
- Pre-push checklist, every time: backend suite, eval set (12/12),
  UI tests, secrets scan of the diff. Push via
  `~/workspace/gh_api_push.py`; verify the remote tip matches;
  update the tracking ref by hand; record the push in a TODO note
  commit after.
- `TODO.md` is the single living list. Read it before implementing
  anything; update it when work closes, changes status, or creates
  a follow-up.

### Frozen scope

- Frozen rules stay frozen: a failed test restarts only as a new
  pre-registered attempt; never tune mid-test. (0DTE paper run.)
- The recorded eval set is frozen: never edit a case to make it
  pass. A deliberate behavior change updates the case in the same
  change, with the reason in the commit message.
- Generated capability drafts and questions are never merged
  unedited; the test run gates the merge.
- "Not now" stays not now: the guardrail package, Conductor,
  External Secrets Operator, relevance ranking — parked until he
  re-raises them. Record the hold as a TODO note; don't build it.

### Secrets and tenant values

- Committed files never contain real account IDs, tenant URLs, OIDC
  IDs, keys, or passwords. Values arrive via gitignored local files
  or deploy-time variables (`${AWS_ACCOUNT_ID}`). (Nov 30.)
- The local-only Secret template is gitignored and in no
  kustomization; its placeholder password is deliberately
  non-functional.
- Never ask him to paste a GitHub token in chat. A volunteered token
  is used transiently for that one task only, never stored or
  repeated.
- Never propose building another ChatGPT or a clone.

### Files and naming

- The target layout is written down (`deploy/k8s/README.md`), not
  carried in screenshots. New folders follow `base/` /
  `overlays/<env>/` / `cloud_resources/<env>/`.
- Sample / placeholder files use the exact names of the real files
  they stand in for — no `.sample` suffix — with placeholder content
  and a header saying so; no kustomization applies them until they
  are real. (Nov 29 rename.)
- Environment-specific files live in an overlay, never in `base/`.

### Docs

- Docs are organized as a book (six parts, `doc/README.md`); every
  document carries its own `Contents` section; `doc/README.md` is
  the central index. A new doc gets an index row in the same change.
- Don't invent content. Mark unknowns as unknown; verify a listing
  live, with its posted or updated date, before citing it.
- After a migration or delete, verify memorable verbatim lines live,
  not just block counts. When something is flagged lost, say which
  items were truly lost vs only buried, then restore the lost ones
  in place.

### Reviews

- Code review uses several fresh-context reviewers under one
  coordinator, landing a single graded report that re-checks the old
  review's items. (Oct 24, Nov 6.)
- Own a self-caught mistake at once, with the exact fix.
- Split findings into fixable-now vs needs-his-call, and ask the one
  concrete question instead of starting the part that needs a scope
  decision.

### Communication

- Acknowledge promptly when longer work is under way; never leave a
  silent gap. (Nov 25: "Are you still working?" three times in
  eight minutes.)
- Answer the exact question asked; verify it in the code; stop
  there. When a question is ambiguous, answer the most likely
  reading briefly and ask about the other.
- Why-questions get a concrete example first. (Multi-agent: the bank
  security-boundary example.)
- When he redirects a plan, switch immediately rather than
  defending the original.
- One nudge only for an unanswered offer, then leave it alone. Work
  at his pace: slow down, get organized before showing results;
  don't rush ahead or invent commitments.

### Sync between copies

- New files travel by push / pull, not by photo transcription. The
  photo loop is the test loop (see Purpose) — but the rule still
  governs new files created on either copy.
- Before comparing versions, check `git status` on the laptop copy:
  untracked-vs-tracked confusion makes the comparison look wrong.
  (Nov 30: overlay files showed as untracked after a push.)
- The laptop copy is the test ground: VM output is pulled down and
  tested there; results come back as the next instruction.

## Part 3 — Keeping the standards alive

- **Trigger-based refinement.** Any back-and-forth a standard should
  have prevented → amend the standard in the same change. The fix
  and the rule land together.
- **Cadence.** Review this file at every merge / push milestone:
  promote open decisions to decided, prune rules that never fired,
  retire rules that no longer fit. No scheduled review — refinement
  happens in the flow of work, not by calendar.
- **Ownership.** Versioned in the repo like any other doc. Rahul's
  decisions outrank the standards — a conflict resolves in favor of
  his current instruction, and the standard is amended to match.
- **Bar for entry.** A standard earns its place by preventing a real
  round. If it never fires, it gets removed — the file stays short
  enough to be read.
- **Amendment log.** Dated entries below, one line each.

## Amendment log

- 2026-11-30: created from the Oct 1–Nov 30 back-and-forth review —
  deployment strategies, working standards, and the review process.
- 2026-11-30: rewritten concise — four strategies (local without a
  container, local in a container, Kubernetes, serverless), per
  Rahul's framing; working standards and review process trimmed.
  Framed as a reusable template: a new project copies the file and
  replaces only the project-specific values.
- 2026-12-01: consolidated — the four ways now live here with their
  steps (run-locally.md and lambda.md absorbed and deleted; the
  deploy READMEs shrunk to artifact-specific reference). Template
  now also lists the files to copy into a new project.
- 2026-12-01: self-review pass — fixed three followability bugs
  carried over from the old docs (Lambda build ran from the wrong
  directory and never pushed; the EKS block mixed stack-dir and
  repo-root commands; kind build needs the tenant exports first).
