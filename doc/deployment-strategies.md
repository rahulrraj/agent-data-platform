# Deployment strategies

## Contents

- [Purpose](#purpose)
- [Where things go](#where-things-go)
- [Rules for every way](#rules-for-every-way)
- [1. Run locally](#1-run-locally)
- [2. Run locally in a container](#2-run-locally-in-a-container)
- [3. Run in EKS](#3-run-in-eks)
- [4. Run on Lambda](#4-run-on-lambda)
- [Amendment log](#amendment-log)

## Purpose

Every project has exactly four ways to run it. This file is the
template: what each way is, and what scripts and instructions go in
`deploy/` for it. An agent starting a new project follows this file
with no guidance.

A new project copies this file, `deploy/`, and `.github/workflows/`
(or `.gitlab-ci.yml`) as-is and replaces only the project-specific
values: the project name, the model backend, the identity provider,
the Secret and image names, the ports, and the sizes.

Detail — settings tables, manifest notes, Terraform reference,
troubleshooting — lives in the `deploy/` READMEs, not here.

## Where things go

| Way | Deploy-folder contents |
| --- | --- |
| 1. Run locally | Nothing — runs from the repo root |
| 2. Local, in a container | `deploy/local/run.sh`, `front-door.conf` |
| 3. Run in EKS | `deploy/k8s/base/`, `deploy/k8s/overlays/<env>/`, `deploy/k8s/cloud_resources/<env>/` (Crossplane), `deploy/terraform/stacks/aws-eks/`; kind rehearsal uses `deploy/local/kind-config.yaml` |
| 4. Run on Lambda | `Dockerfile.lambda` (repo root), `deploy/terraform/stacks/aws-lambda/`, `deploy/terraform/modules/` |

## Rules for every way

- **App-only.** The repo expects infrastructure to exist (cluster,
  VPC, Postgres where the stack says so) and takes it as input.
- **One image, every environment.** Environment values load at
  runtime (the UI reads `/config.json`, rendered from container env
  at startup), never baked at build time.
- **Secrets and tenant values never live in committed files.** They
  arrive via gitignored local files or deploy-time variables.
- **Defaults must match the real backend.** A default naming a
  backend that isn't there breaks readiness (kind once defaulted to
  Ollama with no Ollama in the cluster).
- **The origin must be registered in Okta** as a sign-in redirect URI
  **and** a Trusted Origin (CORS), exactly. Each way below has its
  own origin.

## 1. Run locally

Run it directly on your machine, no Docker needed. Fastest dev loop.

- **Expects:** Python + Node + env (model provider, tenant).
- **Creates:** nothing. **Origin:** `http://localhost:5173`.
- **Front door:** Vite dev server `:5173` proxies `/api/*` — no CORS
  setup needed.

Two terminals, from the repo root:

```bash
# terminal 1 — the API on :8000
pip install -e ".[dev]"        # once; or use the venv that has the deps
export AUTH_ISSUER=https://<tenant>.oktapreview.com/oauth2/<auth-server-id>
export AUTH_AUDIENCE=api://<your api audience>
export AGENT_MODEL_PROVIDER=bedrock
export AWS_REGION=us-east-1
python -m agent_api.main
```

```bash
# terminal 2 — the UI on :5173
cd src/ui
npm ci                          # once — node_modules is not committed
# Edit src/ui/public/config.json with your tenant values (issuer,
# client id; apiUrl stays empty — Vite proxies /api/*).
npm run dev
```

Open `http://localhost:5173` and sign in.

**Providers:** Ollama is the default; Gemini needs `GEMINI_API_KEY`;
Bedrock needs AWS credentials with model access in `us-east-1`.
Details in [`configuration.md`](configuration.md).

**No-auth dev shortcut** (never for a shared deployment): skip the
Okta values; set `AUTH_DISABLED=true` for the API and
`"authDisabled": true` in `src/ui/public/config.json`. Never set
`AUTH_DISABLED` together with `AUTH_ISSUER` — pick one.

## 2. Run locally in a container

Build the image and run it in a container on your laptop.

- **Expects:** Docker + SSO creds + tenant env.
- **Creates:** 2 images, 3 containers (API, UI, front-door nginx).
- **Origin:** `http://localhost:8501`.
- **Front door:** nginx on host `:8501`, logging `$uri` only — the
  Okta `?code=...` never hits the log.
- **Images:** base images from ECR Public (Docker Hub rate limits).

```bash
export AWS_PROFILE=<your SSO profile>
export AUTH_ISSUER=https://<tenant>.oktapreview.com/oauth2/<auth-server-id>
export AUTH_AUDIENCE=api://<your api audience>
export OIDC_CLIENT_ID=<the Okta SPA app's client id>

deploy/local/run.sh build   # base images (ECR Public) + API + UI images
deploy/local/run.sh up      # network + 3 containers, fresh AWS creds
deploy/local/run.sh down    # remove the containers
```

Open `http://localhost:8501`. Settings table, notes that bite
(short-lived creds, UI restart vs rebuild, capability rebuilds), and
troubleshooting live in
[`deploy/local/README.md`](../deploy/local/README.md).

## 3. Run in EKS

The cluster already exists — EKS, kind, or whatever — and is never
created by this repo. You create only what the app needs, as manifest
files, using Crossplane, so it can be deployed.

- **Cloud resources** (`deploy/k8s/cloud_resources/<env>/`,
  ArgoCD-synced): ECR repos (Observe-only) and the IRSA role (fully
  managed). The AWS account is never in a manifest:
  `${AWS_ACCOUNT_ID}`, resolved at apply time. One IAM role is still
  created out-of-band to bootstrap the controller.
- **Workload** (`deploy/k8s/base/`, env values in `overlays/<env>/`):
  namespace, ServiceAccount, ConfigMap, Deployments, Services,
  Ingress. The Secret is created by hand or from Terraform outputs
  **before** the Deployments; its template is gitignored and in no
  kustomization.
- **Never set `AUTH_DISABLED=true` together with an issuer** — the
  code has no both-set error and disabled silently wins.
- **Local rehearsal:** kind — the same manifests on a local cluster.
  Steps live in [`deploy/k8s/README.md`](../deploy/k8s/README.md),
  not a fifth way.

**EKS steps:** [`deploy/k8s/README.md`](../deploy/k8s/README.md)
(EKS — existing cluster). Terraform (`aws-eks`) creates only the ECR
repos, OIDC provider, and IRSA role, taking an existing cluster
(`EKS_CLUSTER_NAME` repo variable) + Postgres (`TF_VAR_postgres_dsn`
secret); the `deploy-eks` workflow runs the same steps. Terraform
reference lives in
[`deploy/terraform/README.md`](../deploy/terraform/README.md).

## 4. Run on Lambda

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
  CloudFront + WAF only). API Gateway is rejected (29s cap) and used
  nowhere.

**Lambda steps:** [`deploy/terraform/README.md`](../deploy/terraform/README.md)
(First deployment). Required function env vars, CORS, and the state
hazard live there too.

## Amendment log

- 2026-11-30: created from the Oct 1–Nov 30 back-and-forth review —
  deployment strategies, working standards, and the review process.
- 2026-12-01: consolidated — the four ways now live here with their
  steps (run-locally.md and lambda.md absorbed and deleted).
- 2026-12-01: rewritten concise — only the four ways and what goes
  in `deploy/` for each. Working standards moved to
  `doc/working-standards.md`; kind steps, troubleshooting, and
  operational detail moved to the `deploy/` READMEs. EKS steps live
  in `deploy/k8s/README.md`, Lambda steps in
  `deploy/terraform/README.md` (First deployment).
