variable "cluster_name" {
  description = "kind cluster name. Different from the \"llm\" cluster that `make cluster-up` creates."
  type        = string
  default     = "llm-tf"
}
