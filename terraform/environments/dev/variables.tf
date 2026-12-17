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

variable "domain_name" {
  description = "Public domain for the dev hosted zone and certificate (e.g. example.com). Required: set it in terraform.tfvars (gitignored)."
  type        = string
}

variable "alb_dns_name" {
  description = "DNS name of the dev ALB created by the Ingress. Leave null until the ALB exists, then set it to create petclinic-dev.{domain_name}."
  type        = string
  default     = null
}

variable "alb_zone_id" {
  description = "Canonical hosted zone ID of the dev ALB. Set together with alb_dns_name."
  type        = string
  default     = null
}

variable "create_openai_api_key" {
  description = "Create the OpenAI API key secret in Secrets Manager. Keep false until an OpenAI key is available (it is paid API usage)."
  type        = bool
  default     = false
}

variable "openai_api_key" {
  description = "OpenAI API key for genai-service. Ephemeral and sensitive: never stored in state or plans. Required only when create_openai_api_key is true. Set via TF_VAR_openai_api_key or terraform.tfvars (gitignored)."
  type        = string
  default     = null
  sensitive   = true
  ephemeral   = true
}
