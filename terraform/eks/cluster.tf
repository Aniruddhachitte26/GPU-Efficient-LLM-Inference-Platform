# The EKS control plane: AWS runs the Kubernetes API server and its database for us.

# An IAM role is a set of permissions that an AWS service can use.
resource "aws_iam_role" "cluster" {
  name = "${var.name}-cluster"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "eks.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "cluster" {
  role       = aws_iam_role.cluster.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
}

resource "aws_eks_cluster" "this" {
  name     = var.name
  role_arn = aws_iam_role.cluster.arn
  version  = var.kubernetes_version

  # Old versions move to "extended support", which costs 6x more per hour. STANDARD makes AWS
  # upgrade the cluster instead of charging for that.
  upgrade_policy {
    support_type = "STANDARD"
  }

  # Whoever runs `terraform apply` becomes cluster admin.
  access_config {
    authentication_mode                         = "API"
    bootstrap_cluster_creator_admin_permissions = true
  }

  vpc_config {
    subnet_ids              = aws_subnet.public[*].id
    endpoint_public_access  = true
    public_access_cidrs     = [var.allowed_cidr]
    endpoint_private_access = true # nodes use this, since allowed_cidr does not include them
  }

  # On destroy, the permissions must outlive the cluster or AWS can't clean up after it.
  depends_on = [aws_iam_role_policy_attachment.cluster]
}
