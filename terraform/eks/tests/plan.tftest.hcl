# `terraform test` with a mocked AWS: no account, no credentials, no cost.
# It checks our own choices. It can't prove that AWS accepts them.

mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = { names = ["us-east-1a", "us-east-1b", "us-east-1c"] }
  }
}

variables {
  allowed_cidr = "203.0.113.7/32"
}

run "gpu_is_off_by_default" {
  command = plan

  assert {
    condition     = aws_eks_node_group.gpu.scaling_config[0].desired_size == 0
    error_message = "The GPU node must not start unless gpu_enabled = true."
  }
  assert {
    condition     = aws_eks_node_group.gpu.capacity_type == "SPOT"
    error_message = "The cheaper spot price must be the default."
  }
}

run "gpu_can_be_switched_on" {
  command = plan

  variables {
    gpu_enabled = true
  }

  assert {
    condition     = aws_eks_node_group.gpu.scaling_config[0].desired_size == 1
    error_message = "gpu_enabled = true must start one GPU node."
  }
  assert {
    condition     = one(aws_eks_node_group.gpu.taint).key == "nvidia.com/gpu"
    error_message = "Without the taint, ordinary pods could take space on the GPU node."
  }
}

run "costs_and_access_stay_limited" {
  command = plan

  assert {
    condition     = aws_eks_cluster.this.upgrade_policy[0].support_type == "STANDARD"
    error_message = "Extended support costs 6x more per hour."
  }
  assert {
    condition     = tolist(aws_eks_cluster.this.vpc_config[0].public_access_cidrs) == tolist(["203.0.113.7/32"])
    error_message = "Only allowed_cidr may reach the Kubernetes API."
  }
  assert {
    condition     = length(distinct(aws_subnet.public[*].availability_zone)) == 2
    error_message = "EKS needs subnets in two availability zones."
  }
}

run "open_api_is_rejected" {
  command = plan

  variables {
    allowed_cidr = "0.0.0.0/0"
  }

  expect_failures = [var.allowed_cidr]
}
