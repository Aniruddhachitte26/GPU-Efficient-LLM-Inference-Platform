output "kubeconfig_command" {
  description = "Run this once so kubectl can reach the cluster"
  value       = "aws eks update-kubeconfig --region ${var.region} --name ${aws_eks_cluster.this.name}"
}
