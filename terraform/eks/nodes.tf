# The machines that run our pods: one small CPU node, and one GPU node that is off by default.

resource "aws_iam_role" "node" {
  name = "${var.name}-node"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "node" {
  for_each = toset([
    "AmazonEKSWorkerNodePolicy",          # join the cluster
    "AmazonEKS_CNI_Policy",               # give pods network addresses
    "AmazonEC2ContainerRegistryPullOnly", # download AWS's system images
  ])

  role       = aws_iam_role.node.name
  policy_arn = "arn:aws:iam::aws:policy/${each.value}"
}

# Runs system pods, monitoring and the k6 load generator, so they don't disturb the GPU node.
resource "aws_eks_node_group" "cpu" {
  cluster_name    = aws_eks_cluster.this.name
  node_group_name = "cpu"
  node_role_arn   = aws_iam_role.node.arn
  subnet_ids      = aws_subnet.public[*].id

  ami_type       = "AL2023_x86_64_STANDARD"
  instance_types = ["t3.large"] # 2 CPUs, 8 GiB
  disk_size      = 20

  scaling_config {
    min_size     = 1
    desired_size = 1
    max_size     = 1
  }

  # Nodes need a way to the internet before they can join.
  depends_on = [aws_iam_role_policy_attachment.node, aws_route_table_association.public]
}

resource "aws_eks_node_group" "gpu" {
  cluster_name    = aws_eks_cluster.this.name
  node_group_name = "gpu"
  node_role_arn   = aws_iam_role.node.arn
  subnet_ids      = aws_subnet.public[*].id

  ami_type       = "AL2023_x86_64_NVIDIA" # NVIDIA driver and container toolkit included
  instance_types = ["g4dn.xlarge"]        # one T4, the same GPU as Phase 4; 4 CPUs, 16 GiB
  capacity_type  = var.gpu_capacity_type
  disk_size      = 60 # CUDA images are several GB

  scaling_config {
    min_size     = 0
    desired_size = var.gpu_enabled ? 1 : 0
    max_size     = 1
  }

  # The NVIDIA device plugin only runs on nodes with this label.
  labels = { "nvidia.com/gpu.present" = "true" }

  # Keeps every pod that doesn't ask for a GPU off this node.
  taint {
    key    = "nvidia.com/gpu"
    value  = "present"
    effect = "NO_SCHEDULE"
  }

  depends_on = [aws_iam_role_policy_attachment.node, aws_route_table_association.public]
}
