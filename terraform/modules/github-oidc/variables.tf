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

variable "github_owner_id" {
  description = "Numeric GitHub ID of the owner. Set with github_repo_id when the repo uses immutable OIDC subjects (check: gh api repos/{owner}/{repo}/actions/oidc/customization/sub)."
  type        = number
  default     = null
}

variable "github_repo_id" {
  description = "Numeric GitHub ID of the application repository. Set with github_owner_id when the repo uses immutable OIDC subjects."
  type        = number
  default     = null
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
