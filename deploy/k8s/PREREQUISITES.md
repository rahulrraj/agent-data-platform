# Prerequisites — what must already exist

Everything the manifests in this folder expect to find in place.
Nothing here creates any of it. Derived from what the manifests
reference (`base/`, `overlays/`, `cloud_resources/`).

- **A cluster.** An existing Kubernetes cluster (EKS, GKE, AKS,
  on-prem, or kind for a local rehearsal) with `kubectl` access.
  The manifests never create a cluster.
- **An ingress controller.** NGINX, installed in the cluster — the
  Ingress sets `ingressClassName: nginx`.
- **A load balancer.** On EKS the ingress controller provisions one;
  the Ingress gets a load-balancer address. DNS for the Ingress host
  must point at it (a manual Route 53 A alias, or external-dns).
  Kind uses `http://localhost` instead — no load balancer, no DNS.
- **Crossplane.** Installed in the cluster, with the AWS provider and
  a ProviderConfig named `default` — the `cloud_resources/` manifests
  reference it.
- **ArgoCD syncing `cloud_resources/<env>/`** (or apply those
  manifests by hand). That is what creates the ECR repos and the
  IRSA role.
- **The cluster's OIDC identity provider.** Created by the Terraform
  `aws-eks` stack. The IRSA role's trust policy needs it, and the
  `iam-role.yaml` placeholders take its ID.
- **Postgres.** An existing database, reachable from the cluster; its
  DSN goes into the `agent-platform-secrets` Secret. (The sandbox
  overlay's in-cluster StatefulSet is dev-only.)
- **The Okta SPA app.** The Ingress host registered as its sign-in
  redirect URI and trusted origin; issuer, audience, and client id
  go in the ConfigMap (`base/configmap.yaml`).
- **The images.** The API + UI images built and pushed to the ECR
  repos (`agent-data-platform`, `agent-data-platform-ui`) — the
  pipeline does this; the Deployments reference them by those names.
- **TLS for real traffic.** The Ingress serves plaintext HTTP by
  default. Before exposing real traffic: cert-manager plus a
  ClusterIssuer, and the `tls:` block in `base/ingress.yaml`.
