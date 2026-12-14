# petclinic-platform: ecr module — inputs (technical-spec.md#ecr-container-registry)

variable "project" {
  description = "Project name used in repository names and tags"
  type        = string
  default     = "petclinic"
}

variable "environment" {
  description = "Deployment environment (dev or prod). Repositories are created under the petclinic-{environment}/ namespace."
  type        = string

  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "environment must be either \"dev\" or \"prod\"."
  }
}

variable "service_names" {
  description = "Microservice names; one ECR repository is created per name"
  type        = list(string)

  validation {
    condition     = length(var.service_names) > 0 && length(var.service_names) == length(distinct(var.service_names))
    error_message = "service_names must be non-empty and contain no duplicates."
  }

  validation {
    condition     = alltrue([for s in var.service_names : can(regex("^[a-z0-9][a-z0-9._-]*$", s))])
    error_message = "Each service name must be a valid ECR repository name segment (lowercase letters, digits, '.', '_', '-')."
  }
}

variable "image_tag_mutability" {
  description = "Tag mutability override. Null derives it from environment: MUTABLE for dev, IMMUTABLE for prod."
  type        = string
  default     = null

  validation {
    condition     = var.image_tag_mutability == null ? true : contains(["MUTABLE", "IMMUTABLE"], var.image_tag_mutability)
    error_message = "image_tag_mutability must be MUTABLE, IMMUTABLE, or null."
  }
}

variable "force_delete" {
  description = "Allow repository deletion while it still contains images. True for dev (teardown/DR tests), false for prod."
  type        = bool
  default     = null
}

variable "untagged_expire_days" {
  description = "Expire untagged images after this many days since push"
  type        = number
  default     = 7

  validation {
    condition     = var.untagged_expire_days >= 1
    error_message = "untagged_expire_days must be at least 1."
  }
}

variable "tagged_keep_count" {
  description = "Number of most recent tagged images to keep per repository"
  type        = number
  default     = 10

  validation {
    condition     = var.tagged_keep_count >= 1
    error_message = "tagged_keep_count must be at least 1."
  }
}

variable "tags" {
  description = "Additional tags merged onto each repository (Project, Environment, ManagedBy come from provider default_tags)"
  type        = map(string)
  default     = {}
}
