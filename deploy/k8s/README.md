# Deploying on Kubernetes (any cloud)

The same manifests run on EKS, GKE, AKS, or on-prem — that is the
cloud-agnostic story. You need a cluster, an ingress controller, and a
container registry. The steps live in
[`doc/deployment-strategies.md`](../../doc/deployment-strategies.md)
§3 (kind and EKS); this file is the manifest reference: the layout,
the two warnings, and manifest-specific notes.

## Layout: base + overlays

- `base/` — shared, environment-independent manifests: namespace,
  ServiceAccount, ConfigMap, API + UI Deployments, Ingress, and its
  kustomization. Every environment applies these.
- `overlays/sandbox/` — standalone dev/sandbox cluster (kind): the
  in-cluster Postgres StatefulSet, the local-only `secret.yaml`
  template, and a kustomization that bases on `../../base`. Apply
  with `kubectl apply -k deploy/k8s/overlays/sandbox`.
- `cloud_resources/<env>/` — Crossplane (Upbound) manifests for the AWS
  resources the cluster consumes (ECR repos, IRSA role), synced by
  ArgoCD. The sandbox-preview ECR repos are Observe-only (Terraform
  already created them); the IRSA role is fully managed. Not applied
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

## ⚠ Read before `kubectl apply -k`

`kubectl apply -k deploy/k8s/overlays/sandbox` applies the base plus
the in-cluster Postgres. That is what a standalone dev cluster
wants. Two things to know:

- **`secret.yaml` is NOT in any kustomization.** It is a local-only
  template (untracked in git; in a fresh clone it does not exist at
  all). Its DSN password is deliberately
  non-functional (`REPLACE-ME-BEFORE-APPLYING`). Create the real
  Secret via §3 of the canonical doc instead — never apply the template.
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
  workflow with the Terraform stack's `irsa_role_arn` output; the
  API Deployment sets `serviceAccountName: agent-api`). The
  ServiceAccount must be applied before the Deployments, or the API
  pods fail to start.
- **Ports**: the UI container listens on 8080 (non-root
  nginx-unprivileged image); the Service maps 80 → 8080, so the
  Ingress is unchanged. The API container runs as UID 10001.
