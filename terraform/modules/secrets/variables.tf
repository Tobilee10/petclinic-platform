# petclinic-platform: secrets module — inputs (technical-spec.md#secrets-management, #irsa-roles)
# Backlog: PETPLAT-33 (secrets), PETPLAT-37 (ESO IRSA role).
# RDS credentials are NOT managed here (owned by the rds module, PETPLAT-23).

variable "project" {
  description = "Project name used in resource names and tags"
  type        = string
  default     = "petclinic"
}

variable "environment" {
  description = "Deployment environment (dev or prod)"
  type        = string

  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "environment must be either \"dev\" or \"prod\"."
  }
}

variable "tags" {
  description = "Additional tags. Required tags (Project, Environment, ManagedBy) always win over these."
  type        = map(string)
  default     = {}
}

variable "secret_recovery_window_in_days" {
  description = "Days a deleted secret is kept recoverable. 0 forces immediate deletion (dev only)."
  type        = number
  default     = 7

  validation {
    condition     = var.secret_recovery_window_in_days == 0 || (var.secret_recovery_window_in_days >= 7 && var.secret_recovery_window_in_days <= 30)
    error_message = "secret_recovery_window_in_days must be 0 or between 7 and 30."
  }
}

variable "create_openai_api_key" {
  description = "Create the OpenAI API key secret. Non-sensitive flag so it can gate count. Requires openai_api_key."
  type        = bool
  default     = false
}

variable "openai_api_key" {
  description = "OpenAI API key for the genai-service. Ephemeral and sensitive: never stored in state or plans. Required when create_openai_api_key is true."
  type        = string
  default     = null
  sensitive   = true
  ephemeral   = true
}

variable "openai_api_key_version" {
  description = "Rotation counter for openai_api_key. Bump it (e.g. 1 -> 2) whenever the key value changes so Terraform writes a new secret version."
  type        = number
  default     = 1

  validation {
    condition     = var.openai_api_key_version >= 1
    error_message = "openai_api_key_version must be 1 or greater."
  }
}

variable "create_config_server_git" {
  description = "Create the optional Config Server Git secret. Non-sensitive flag so it can gate count; requires config_server_git_username and config_server_git_password."
  type        = bool
  default     = false

  validation {
    condition     = !var.create_config_server_git || (var.config_server_git_username != null && var.config_server_git_password != null)
    error_message = "When create_config_server_git is true, both config_server_git_username and config_server_git_password must be set."
  }
}

variable "config_server_git_username" {
  description = "Username for the Config Server Git backend. Ephemeral and sensitive. Used only when create_config_server_git is true."
  type        = string
  default     = null
  sensitive   = true
  ephemeral   = true
}

variable "config_server_git_password" {
  description = "Password/token for the Config Server Git backend. Ephemeral and sensitive. Used only when create_config_server_git is true."
  type        = string
  default     = null
  sensitive   = true
  ephemeral   = true
}

variable "config_server_git_version" {
  description = "Rotation counter for the Config Server Git credentials. Bump it whenever they change."
  type        = number
  default     = 1
}

variable "rds_secret_arn" {
  description = "ARN of the RDS credentials secret (petclinic/{env}/rds-credentials, from the rds module). ESO may read exactly this secret."
  type        = string
}

variable "oidc_provider_arn" {
  description = "IAM OIDC provider ARN of the EKS cluster (from the eks module), used as the IRSA trust principal"
  type        = string
}

variable "oidc_provider_url" {
  description = "OIDC issuer URL of the EKS cluster (from the eks module), e.g. https://oidc.eks.eu-central-1.amazonaws.com/id/XXXX"
  type        = string
}

variable "eso_namespace" {
  description = "Kubernetes namespace where External Secrets Operator runs (technical-spec.md#secrets-management)"
  type        = string
  default     = "external-secrets"
}

variable "eso_service_account_name" {
  description = "ServiceAccount name used by External Secrets Operator (must match the ClusterSecretStore and the install script)"
  type        = string
  default     = "external-secrets-sa"
}
