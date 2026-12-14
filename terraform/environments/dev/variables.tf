variable "aws_region" {
  description = "AWS region for all resources"
  type        = string
  default     = "eu-central-1"
}

variable "environment" {
  description = "Deployment environment (dev or prod)"
  type        = string

  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "environment must be either \"dev\" or \"prod\"."
  }
}

variable "project" {
  description = "Project name, used in resource naming and the Project tag"
  type        = string
  default     = "petclinic"
}

variable "eks_public_access_cidrs" {
  description = "CIDRs allowed to reach the dev EKS public API endpoint. Required: set your own IP/32 in terraform.tfvars (gitignored)."
  type        = list(string)
}
