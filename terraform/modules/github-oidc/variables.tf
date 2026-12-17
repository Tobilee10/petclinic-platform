# petclinic-platform: github-oidc module inputs (technical-spec.md#cicd-pipeline, PETPLAT-52).

variable "project" {
  description = "Project name used in resource names and tags"
  type        = string
  default     = "petclinic"
}

variable "environment" {
  description = "Deployment environment whose ECR repositories the role may push to (dev or prod)"
  type        = string

  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "environment must be either \"dev\" or \"prod\"."
  }
}

variable "github_owner" {
  description = "GitHub user or organization that owns the application repository (derived from the app repo origin URL)"
  type        = string
}

variable "app_repository" {
  description = "Application repository name (the build workflow runs in this repo)"
  type        = string
  default     = "spring-petclinic-microservices"
}

variable "app_branch" {
  description = "Branch whose workflow runs may assume the role"
  type        = string
  default     = "main"
}

variable "ecr_repository_prefixes" {
  description = "ECR repository name prefixes the role may push to, e.g. petclinic-dev (images are petclinic-dev/<service>)"
  type        = list(string)
  default     = ["petclinic-dev"]
}

variable "tags" {
  description = "Additional tags. Required tags (Project, Environment, ManagedBy) always win over these."
  type        = map(string)
  default     = {}
}
