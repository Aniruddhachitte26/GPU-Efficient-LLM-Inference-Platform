# Email alerts when AWS spending grows. Separate from terraform/eks on purpose: destroying the
# cluster after a session must not remove the alarm.
# An alert only warns, hours late at times. It does not stop anything. `make eks-down` does.
terraform {
  required_version = ">= 1.9"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }
}

variable "alert_email" {
  description = "Where AWS sends the alerts. Set it in terraform.tfvars (gitignored)."
  type        = string
}

variable "monthly_limit_usd" {
  description = "Monthly budget for the whole AWS account"
  type        = number
  default     = 10
}

provider "aws" {
  region = "us-east-1"
}

resource "aws_budgets_budget" "monthly" {
  name         = "llm-platform-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.monthly_limit_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  # By default a budget subtracts credits, so spending paid by credits would never raise an alert.
  cost_types {
    include_credit = false
    include_refund = false
  }

  # Money already spent.
  dynamic "notification" {
    for_each = [20, 50, 100]
    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value
      threshold_type             = "PERCENTAGE"
      notification_type          = "ACTUAL"
      subscriber_email_addresses = [var.alert_email]
    }
  }

  # AWS expects the month to end above the limit.
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.alert_email]
  }
}
