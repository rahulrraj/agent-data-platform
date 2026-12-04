# Deploying on Kubernetes (any cloud)

The same manifests run on EKS, GKE, AKS, or on-prem — that is the
cloud-agnostic story. You need a cluster, an ingress controller, and a
container registry. This file is the manifest reference: the layout,
the kind rehearsal, the EKS steps, the two warnings, and
manifest-specific notes. What must already exist before you apply
anything is listed in [`PREREQUISITES.md`](PREREQUISITES.md). The
three ways to run the project are mapped
in [`doc/guidelines/deployment-strategies.md`](../../doc/guidelines/deployment-strategies.md).

## Contents

- [Prerequisites](#prerequisites)
- [Layout: base + overlays](#layout-base--overlays)
- [Kind — local rehearsal](#kind--local-rehearsal)
- [EKS — existing cluster](#eks--existing-cluster)
- [⚠ Read before `kubectl apply -k`](#-read-before-kubectl-apply--k)
- [⚠ TLS: this template serves plaintext HTTP](#-tls-this-template-serves-plaintext-http)
- [Notes](#notes)
- [Troubleshooting](#troubleshooting)

## Prerequisites

Everything the manifests expect to already exist — the cluster, the
ingress controller and its load balancer, Crossplane, the OIDC
provider, Postgres, the Okta app — is listed in
[`PREREQUISITES.md`](PREREQUISITES.md). Nothing here creates any of
it.

## Layout: base + overlays

- `base/` — shared, environment-independent manifests: namespace,
  ServiceAccount, ConfigMap, API + UI Deployments, Ingress, and its
  kustomization. Every environment applies these.
- `overlays/sandbox/` — standalone dev/sandbox cluster (kind): the
  in-cluster Postgres StatefulSet, the local-only `secret.yaml`
  template, and a kustomization that bases on `../../base`. Apply
  with `kubectl apply -k deploy/k8s/overlays/sandbox`.
- `overlays/kind-localhost/` — the local kind run on
  `http://localhost`: the sandbox overlay (base + in-cluster
  Postgres) with the Ingress host patched to `localhost`. Applied by
  `deploy/local/kind.sh up`, never by hand — kind.sh also substitutes
  the tenant values into a temporary copy first.
- `cloud_resources/<env>/` — Crossplane (Upbound) manifests for the AWS
  resources the cluster consumes (ECR repos, IRSA role), synced by
  ArgoCD. Both the ECR repos and the IRSA role are fully managed by
  Crossplane — nothing in Terraform creates them. Not applied
  by any kustomization.
- Environment-specific files (a mounted capability registry, the
  DATA_CONNECTIONS secret data, an IRSA role reference) belong in an
  overlay, not in `base/`. The three live alongside as samples with
  placeholder values: `capabilities.yaml`,
  `data_connections.json`, `iam-role-reference.yaml` — fill in real
  values and add them to the overlay kustomization when they are real;
  until then they are shape references only, and no kustomization
  applies them. (`data_connections` takes a `private_key` instead of
  `password` where you have one — preferred.)

## Kind — local rehearsal

The kind run is scripted: `deploy/local/kind.sh up` does everything
(cluster, ingress controller, images, Secret, manifests, wait) — see
[deploy/local/README.md](../local/README.md) ("Run it on a local
Kubernetes cluster (kind)"). The overlay it applies is
`overlays/kind-localhost/` (base + sandbox Postgres, Ingress host
`localhost`); the manual steps that used to live here
(`agent-platform.example.com`, self-signed TLS, `/etc/hosts`) are
superseded by it. Teardown: `deploy/local/kind.sh down` (deletes the
whole cluster, including the Postgres data and the loaded images).
`deploy/local/run.sh down` only removes the container stack.

**Status:** written from the manifests and dry-run with fake
binaries, not yet run end to end on a real kind cluster — no cluster
is available on this VM. If a step breaks on a real run, that is a
real finding — bring it back and the script gets fixed.

## EKS — existing cluster

Terraform (`aws-eks`) creates only the cluster OIDC provider, taking
an existing cluster (`EKS_CLUSTER_NAME` repo variable) + Postgres
(`TF_VAR_postgres_dsn` secret). The ECR repos and the IRSA role come
from the Crossplane manifests in `cloud_resources/<env>/`. An NGINX
ingress controller must already be installed in the cluster — see
[PREREQUISITES.md](PREREQUISITES.md) for the full list of what must
already exist. Then deploy the manifests (substitute into temp
copies, never the committed files; skip the in-cluster Postgres and
the placeholder Secret):

```bash
# From the stack dir, capture the outputs first (the Secret needs
# them); the rest runs from the repo root.
cd deploy/terraform/stacks/aws-eks
POSTGRES_DSN=$(terraform output -raw postgres_dsn)
# The IRSA role is a Crossplane manifest, not a Terraform output —
# its name is fixed in cloud_resources/<env>/iam-role.yaml.
IRSA_ROLE_ARN="arn:aws:iam::$(aws sts get-caller-identity --query Account --output text):role/app-irsa-agent-data-platform"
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
same steps. Terraform reference (state backend, variables, OIDC
trust, migration hazard) lives in
[`../terraform/README.md`](../terraform/README.md).

## ⚠ Read before `kubectl apply -k`

`kubectl apply -k deploy/k8s/overlays/sandbox` applies the base plus
the in-cluster Postgres. That is what a standalone dev cluster
wants. Two things to know:

- **`secret.yaml` is NOT in any kustomization.** It is a local-only
  template (untracked in git; in a fresh clone it does not exist at
  all). Its DSN password is deliberately
  non-functional (`REPLACE-ME-BEFORE-APPLYING`). Create the real
  Secret with `deploy/local/kind.sh up` (kind) or the EKS steps below
  instead — never apply the template.
- **Terraform-managed clusters must NOT use the sandbox overlay.**
  The Terraform EKS workflow deliberately SKIPS the in-cluster
  Postgres file (an existing Postgres, supplied to the app-only EKS
  stack as its `postgres_dsn` input, is the conversation store) and
  creates the Secret from Terraform outputs instead. If you apply
  the sandbox overlay on a Terraform-managed cluster, you get a
  second, empty Postgres that nothing should point at.

For a Terraform-managed cluster, use the selective apply in §3 (EKS)
of the canonical doc (namespace → ServiceAccount → Secret →
configmap → Deployments → Ingress), never the sandbox overlay. The
sandbox overlay is only for a standalone dev cluster that genuinely
wants in-cluster Postgres.

## ⚠ TLS: this template serves plaintext HTTP

`base/ingress.yaml` as committed has no `tls:` block and no cert-manager
annotation — the API is served over plaintext HTTP. That is fine for
a local/dev cluster, but **do not expose real traffic through it**:
install cert-manager, add the (commented) annotation + `tls:` block
in `base/ingress.yaml` with a real host and ClusterIssuer, and only then
point DNS at it. The Terraform EKS workflow substitutes the host but
adds no TLS either, so the same warning applies to that path.

## Notes

- **Postgres**: the included StatefulSet (`overlays/sandbox/`) is for
  dev/small prod. For real workloads use RDS / Cloud SQL / Azure
  Database, drop it from the overlay, and point `POSTGRES_DSN` at the
  managed instance.
- **Ollama**: `OLLAMA_HOST` defaults to `http://ollama:11434` (in-cluster).
  Run Ollama in the cluster or point it at an external host. For Gemini,
  set `AGENT_MODEL_PROVIDER=gemini` and `GEMINI_API_KEY`. For Bedrock
  (Sonnet), set `AGENT_MODEL_PROVIDER=bedrock` and put short-lived
  `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` / `AWS_SESSION_TOKEN`
  in `agent-platform-secrets` (kind/dev only — EKS uses IRSA instead).
- **Embedding cache**: each API pod keeps its own `embedding_cache.db`
  (emptyDir). It's a cache — cold pods re-embed on first discovery, then
  share nothing. At thousands of capabilities this is fine; the vectors
  are small and rebuildable.
- **AWS_REGION**: `base/configmap.yaml` sets it (the deploy-eks workflow
  substitutes the real region). A region alone grants no Bedrock
  access — pods assume the IRSA role via the `agent-api`
  ServiceAccount (`base/serviceaccount.yaml`, annotated by the deploy
  workflow with the Crossplane IRSA role ARN). The
  ServiceAccount must be applied before the Deployments, or the API
  pods fail to start.
- **Ports**: the UI container listens on 8080 (non-root
  nginx-unprivileged image); the Service maps 80 → 8080, so the
  Ingress is unchanged. The API container runs as UID 10001.
- **Never set `AUTH_DISABLED=true` together with an issuer** — the
  code has no both-set error and disabled silently wins.
- **On a shared cluster, skip `namespace.yaml`** and use the
  existing namespace (here: `cia`, not `agent-platform`).
- **Route 53:** none anywhere in the repo. Real EKS needs a manual A
  alias to the ingress load balancer (or external-dns); kind uses
  `http://localhost` (no `/etc/hosts` entry).
- **Ingress access log:** `base/ingress.yaml` sets
  `nginx.ingress.kubernetes.io/enable-access-log: "false"` (shared
  controller — the Okta `?code=` must never reach the log). Where you
  own the controller, a `$uri`-based log format is the alternative
  that keeps logs.

## Troubleshooting

- **API pods exit at startup with an AUTH error:** the auth config is
  fail-closed. Either `AUTH_ISSUER` + `AUTH_AUDIENCE` are unset (set
  them), or they are set to placeholders (set your tenant). Check
  with `kubectl -n agent-platform logs deploy/agent-api`.
- **"Sign-in isn't configured" in the UI:** the UI's runtime config
  (`/config.json`) has no issuer/client id. Check `OIDC_CLIENT_ID`
  in `configmap.yaml`, then
  `kubectl -n agent-platform rollout restart deployment/agent-ui`
  (a ConfigMap edit alone does not restart the pods). No rebuild is
  needed — only a restart.
- **Login redirects back with an error / Okta rejects the redirect:**
  the origin is not registered in Okta, or not registered exactly
  (scheme + host + port must match `window.location.origin`).
- **Bedrock calls start failing (kind):** the short-lived SSO
  credentials expired — re-run `deploy/local/kind.sh up` for fresh
  ones (it updates the Secret and restarts the pods).
- **Ingress returns 404 (kind):** the Host header does not match
  `localhost` — open `http://localhost`, not an IP or another
  hostname.
- **UI shows "API offline":** the UI image serves only static files;
  `/api/*` must reach the API through the Ingress. Check the Ingress
  routing before suspecting the API.
