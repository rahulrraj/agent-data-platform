variable "project" {
  description = "Project name, used as a prefix for all resources."
  type        = string
  default     = "agent-data-platform"
}

variable "environment" {
  description = "Environment name (dev, staging, prod)."
  type        = string
  default     = "dev"
}

variable "aws_region" {
  description = "AWS region for all resources."
  type        = string
  default     = "us-east-1"
}

# --- The existing cluster (input, not created) ---

variable "cluster_name" {
  description = "Name of the EXISTING EKS cluster to deploy onto. The cluster, its VPC/subnets, node groups, and addons already exist outside this stack — this stack only reads the cluster (data source) and deploys the application onto it. Pass via -var=cluster_name=... (the deploy workflow reads the EKS_CLUSTER_NAME repo variable)."
  type        = string

  validation {
    condition     = length(var.cluster_name) > 0
    error_message = "cluster_name must be set to the name of the existing EKS cluster — this stack creates no cluster of its own."
  }
}

# --- The existing database (input, not created) ---

variable "postgres_dsn" {
  description = "Postgres DSN for the conversation store (POSTGRES_DSN in the k8s Secret). The database already exists outside this stack — e.g. the RDS instance provisioned by the aws-lambda stack, or any Postgres reachable from the cluster. Sensitive — pass via TF_VAR_postgres_dsn, never a default or a committed value."
  type        = string
  sensitive   = true
}

variable "tags" {
  description = "Extra tags applied to all resources."
  type        = map(string)
  default     = {}
}
