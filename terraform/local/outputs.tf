output "kubectl_context" {
  description = "Use with: kubectl config use-context <value>"
  value       = "kind-${kind_cluster.this.name}"
}
