output "cluster_name" {
  description = "EKS cluster name (for aws eks update-kubeconfig). Echoes the cluster_name input — the cluster pre-exists and is not created by this stack."
  value       = data.aws_eks_cluster.this.name
}

output "cluster_endpoint" {
  description = "EKS cluster API endpoint (read from the existing cluster)."
  value       = data.aws_eks_cluster.this.endpoint
}

output "postgres_dsn" {
  description = "Postgres DSN for the k8s Secret. Sensitive — it echoes the postgres_dsn input (the database itself is outside this stack); feed it to the Secret, see the deploy workflow."
  value       = var.postgres_dsn
  sensitive   = true
}
