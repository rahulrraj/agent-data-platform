# Deployment strategies

> **Generic guideline.** Copy `doc/guidelines/` to a new project; replace only the project-specific values listed below.

## Contents

- [Purpose](#purpose)
- [Project-specific values](#project-specific-values)
- [Where things go](#where-things-go)
- [Rules for every way](#rules-for-every-way)
- [1. Run locally](#1-run-locally)
- [2. Run locally in a container](#2-run-locally-in-a-container)
- [3. Run in Kubernetes](#3-run-in-kubernetes)
- [4. Run serverless](#4-run-serverless)
- [Serving the UI](#serving-the-ui)
- [Amendment log](#amendment-log)

## Purpose

Template. Every project has a minimum of four ways to run it. An
agent starting a new project follows this file and creates each way
under `deploy/` — scripts and instructions included — with no
further guidance. A project may add more ways (a fifth platform,
say); these four are the minimum, not the whole set. Copy
`doc/guidelines/`, `deploy/`, and the CI workflows into the
new project and replace only the project-specific values below.

Nothing in this file describes any one project. Project detail —
settings tables, manifest notes, infra reference, troubleshooting —
lives in that project's `deploy/` READMEs, not here.

## Project-specific values

Replace only these in the copy. Everything else in this file is the
template, not the project.

- Project name, repo name
- Image names, container ports, app ports
- Entry point and start command(s)
- Model backend / provider
- Identity provider (issuer, audience, client id)
- Secret names and keys
- Environment names (`<env>`)
- Sizes (memory, timeout)

## Where things go

| Way | What the agent creates in `deploy/` |
| --- | --- |
| 1. Run locally | Nothing — runs from the repo root; the steps are documented in this file |
| 2. Local, in a container | `deploy/local/`: a build/up/down script, and a front-door config if the project has a UI + API |
| 3. Run in Kubernetes | `deploy/k8s/base/` (workload), `deploy/k8s/overlays/<env>/` (per-env values), `deploy/k8s/cloud_resources/<env>/` (Crossplane manifests for cloud resources) |
| 4. Run serverless | `deploy/terraform/stacks/<serverless>/` (function + role + storage), function packaging (image or zip) |

## Rules for every way

- **App-only.** Infrastructure the project needs already exists
  (cluster, network, database) and is taken as input, never created
  here.
- **One image, every environment.** Environment values load at
  runtime, never baked at build time.
- **Secrets and tenant values never live in committed files.** They
  arrive via gitignored local files or deploy-time variables.
- **Defaults must match a backend that exists.** A default naming
  something that isn't there breaks startup.
- **The app's origin must be registered with the identity provider**
  as a sign-in redirect URI and a trusted origin (CORS), exactly.

## 1. Run locally

Run it directly on the machine, no container runtime needed.
Fastest dev loop.

- **Create:** nothing in `deploy/`. Document the steps in this
  section: install dependencies, required env vars, start
  command(s), and how to reach it.
- If the project has a UI + API, the dev server proxies API calls
  so no CORS setup is needed. The origin is the dev-server origin.
- **No-auth dev shortcut** (never for a shared deployment): an
  explicit dev opt-out flag, never set together with
  identity-provider values.

## 2. Run locally in a container

Build the image and run it in a container on the machine.

- **Create in `deploy/local/`:** a build/up/down script (build the
  images, start the stack, stop it), and a front-door config if the
  project has a UI + API — one origin on the host, the front door
  routing to the containers, so no CORS.
- The front door must never log query strings — sign-in codes travel
  in them.
- Base images from a public registry mirror (the default registry
  rate-limits).
- One image works in every environment: settings load at container
  startup from env, never baked into the image — changing a value is
  a restart, not a rebuild.

## 3. Run in Kubernetes

The cluster already exists and is never created by this project.
Create only what the app needs, as manifest files.

- **Create in `deploy/k8s/base/`:** the workload, defined once —
  namespace, ServiceAccount, ConfigMap, Deployments, Services,
  Ingress. Per-environment values go in
  `deploy/k8s/overlays/<env>/`, never in `base/`.
- **Create in `deploy/k8s/cloud_resources/<env>/`:** Crossplane
  manifests for the cloud resources the app needs (image registry,
  the pod-identity IAM role). Account IDs and provider IDs are
  deploy-time variables, never stored in a manifest. The controller
  itself still needs one IAM role created out-of-band to bootstrap.
- Secrets are created by hand or from infra outputs before the
  Deployments; the template is gitignored and applied by no
  kustomization.
- **Local rehearsal:** the same manifests on a local cluster — a
  line under this way, not a fifth way.

## 4. Run serverless

Run it as a function, behind the provider's function URL or a CDN
front door.

- **Create:** a function entrypoint that adapts the same app (no
  business-logic changes), a function image or package, and an infra
  stack that takes an existing network as input and creates only the
  function, its execution role, and the storage the app needs. A UI,
  if any, is served from object storage + CDN, not from the function.
- Do not put an API gateway with a short timeout in front of a
  long-running app — use the function URL (streaming response where
  supported).
- Auth default is the provider's IAM auth; anonymous access is
  dev-only, behind the CDN + WAF.

## Serving the UI

If the project has a UI, it is served one of two ways. Pick per
environment — the UI build is the same either way; only where it
runs changes.

- **Kubernetes pod.** The UI runs as a Deployment + Service behind
  the Ingress, on the same origin as the API — no CORS. It deploys
  with the manifests and needs the cluster running. Settings load
  at container startup from env (runtime config), never baked into
  the image.
- **CloudFront.** The UI is built once, uploaded to object storage,
  and served from the CDN. Fast at the edge and independent of the
  cluster, but a separate origin (the API needs CORS), each deploy
  needs a cache invalidation, and it is a separate deploy step.

Use the pod when the UI and API ship together; use CloudFront when
the UI must stay up independently of the cluster or serve globally.

## Amendment log

- 2026-12-01: rewritten as a project-agnostic template — the four
  ways, what the agent creates in `deploy/` for each, and the values
  to replace. No project-specific values remain.
- 2026-12-02: UI serving added — two ways (Kubernetes pod,
  CloudFront), picked per environment.
