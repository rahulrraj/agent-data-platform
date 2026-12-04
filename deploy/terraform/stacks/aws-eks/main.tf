# AWS EKS stack: deploys the application onto an EXISTING EKS cluster.
# The cluster itself — its control plane, node groups, addons, VPC and
# subnets — is NOT created here. It already exists, owned outside this
# stack, and is taken as an input (var.cluster_name, read back through
# the aws_eks_cluster data source). Neither is Postgres: the database
# already exists and its DSN is supplied as the postgres_dsn variable,
# which the pipeline writes into the k8s Secret.
#
# What this stack DOES create (one thing): the cluster's OIDC identity
# provider. It is cluster bootstrap — one provider per cluster, derived
# from the cluster's own issuer URL — and the IRSA role's trust policy
# needs it to exist. Everything else the cluster consumes comes from
# the manifests, not Terraform:
# - ECR repositories for the API + UI images: Crossplane manifests in
#   deploy/k8s/cloud_resources/<env>/ecr.yaml (fully managed).
# - The IRSA role the API pods assume for Bedrock: Crossplane manifests
#   in deploy/k8s/cloud_resources/<env>/iam-role.yaml (fully managed).
#   The ServiceAccount itself lives in deploy/k8s/base/
#   (serviceaccount.yaml) and is annotated by the pipeline with the
#   role ARN — the workload stays defined by the manifests.
#
# The workload itself stays defined by deploy/k8s/base/ — this stack does
# NOT duplicate the Deployment/Service/Ingress spec. The deploy
# pipeline applies those manifests to this cluster with the ECR image
# URLs substituted in.
#
# Differences from the Lambda stack, stated plainly:
# - The UI runs in-cluster (nginx, per deploy/k8s/base/ui-deployment.yaml),
#   so this stack does NOT create the S3 + CloudFront frontend module.
# - The in-cluster Postgres StatefulSet in deploy/k8s/overlays/sandbox is NOT applied:
#   Postgres already exists outside this stack; its DSN comes in as
#   the postgres_dsn variable and the pipeline points the k8s Secret
#   at it.
# - Bedrock access for pods is IRSA (OIDC provider + service-account
#   role). The OIDC provider is created here; the role itself is a
#   Crossplane manifest. The Lambda stack covers Bedrock via its
#   execution role.

locals {
  common_tags = merge(var.tags, {
    Project     = var.project
    Environment = var.environment
    ManagedBy   = "terraform"
    Stack       = "aws-eks"
  })
}

# The existing cluster: name in, endpoint/CA/OIDC issuer back out.
# If the name is wrong the plan fails here, before creating anything.
data "aws_eks_cluster" "this" {
  name = var.cluster_name
}

# IRSA: the OIDC identity provider for the existing cluster. One
# provider per cluster (per issuer URL) — if another stack or process
# already manages this cluster's provider, this resource conflicts
# with it (EntityAlreadyExists) and must be imported or removed, not
# duplicated.
resource "aws_iam_openid_connect_provider" "this" {
  url = data.aws_eks_cluster.this.identity[0].oidc[0].issuer

  client_id_list = ["sts.amazonaws.com"]

  # Well-known EKS OIDC thumbprint (the root CA all EKS OIDC issuers
  # share). Pinned instead of resolving it per apply via the tls
  # provider, so this stack needs no extra provider.
  thumbprint_list = ["9e99a48a9960b14926bb7f3b02e22da2b0ab7280"]

  tags = local.common_tags
}
