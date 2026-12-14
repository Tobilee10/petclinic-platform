provider "aws" {
  region = var.aws_region

  # Required tags (technical-spec.md#general-project-parameters) applied to every resource.
  default_tags {
    tags = local.common_tags
  }
}

locals {
  common_tags = {
    Project     = var.project
    Environment = var.environment
    ManagedBy   = "terraform"
  }
}
