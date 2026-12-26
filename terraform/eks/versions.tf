# State stays in a local file (gitignored): one person, one laptop, short sessions.
# Never delete terraform.tfstate while the cluster exists, or Terraform can't destroy it.
terraform {
  required_version = ">= 1.9"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }
}

provider "aws" {
  region = var.region

  # Every resource gets this tag, so leftovers are easy to find in the AWS console.
  default_tags {
    tags = { Project = var.name }
  }
}
