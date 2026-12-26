variable "name" {
  description = "Name of the cluster and prefix for everything around it"
  type        = string
  default     = "llm-gpu"
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "kubernetes_version" {
  description = "Same minor version as the kind cluster. Check that EKS still has it in standard support."
  type        = string
  default     = "1.37"
}

variable "allowed_cidr" {
  description = "Only this address may reach the Kubernetes API. Your own: \"$(curl -s https://checkip.amazonaws.com)/32\""
  type        = string

  validation {
    condition     = can(cidrhost(var.allowed_cidr, 0)) && !endswith(var.allowed_cidr, "/0")
    error_message = "Use a specific range such as 203.0.113.7/32, not the whole internet."
  }
}

variable "gpu_enabled" {
  description = "Start the GPU node. Off by default because it is the most expensive part."
  type        = bool
  default     = false
}

variable "gpu_capacity_type" {
  description = "SPOT is cheaper but AWS can take the node back. Use ON_DEMAND for final benchmark runs."
  type        = string
  default     = "SPOT"

  validation {
    condition     = contains(["SPOT", "ON_DEMAND"], var.gpu_capacity_type)
    error_message = "Use SPOT or ON_DEMAND."
  }
}
