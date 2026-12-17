# petclinic-platform: rds module — inputs (technical-spec.md#rds-database, #terraform-modules)
# Backlog: PETPLAT-22 (instance), PETPLAT-23 (credentials in Secrets Manager).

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

variable "subnet_ids" {
  description = "Subnet IDs for the DB subnet group (the VPC public subnets)"
  type        = list(string)

  validation {
    condition     = length(var.subnet_ids) >= 2
    error_message = "subnet_ids must contain at least 2 subnets in different AZs (DB subnet group requirement)."
  }
}

variable "security_group_id" {
  description = "RDS security group ID (from the vpc module; allows 3306 from the EKS node SG only)"
  type        = string
}

variable "instance_class" {
  description = "RDS instance class (Graviton, free tier eligible)"
  type        = string
  default     = "db.t4g.micro"
}

variable "engine_version" {
  description = "MySQL major version. Minor versions are auto-upgraded by AWS."
  type        = string
  default     = "8.0"
}

variable "allocated_storage" {
  description = "Initial storage in GB"
  type        = number
  default     = 20
}

variable "max_allocated_storage" {
  description = "Maximum storage in GB for storage autoscaling. Must be >= allocated_storage."
  type        = number
  default     = 20

  validation {
    condition     = var.max_allocated_storage >= var.allocated_storage
    error_message = "max_allocated_storage must be greater than or equal to allocated_storage."
  }
}

variable "multi_az" {
  description = "Multi-AZ deployment. Disabled in both envs for cost (learning project)."
  type        = bool
  default     = false
}

variable "backup_retention_period" {
  description = "Automated backup retention in days (dev 7, prod 30)"
  type        = number
  default     = 7

  validation {
    condition     = var.backup_retention_period >= 1 && var.backup_retention_period <= 35
    error_message = "backup_retention_period must be between 1 and 35 days."
  }
}

variable "skip_final_snapshot" {
  description = "Skip the final snapshot on destroy (true for dev, false for prod)"
  type        = bool
  default     = true
}

variable "deletion_protection" {
  description = "Deletion protection on the DB instance"
  type        = bool
  default     = false
}

variable "db_name" {
  description = "Name of the shared application database (all 3 domain services use it)"
  type        = string
  default     = "petclinic"
}

variable "master_username" {
  description = "RDS master username (stored in the Secrets Manager secret)"
  type        = string
  default     = "petclinic"
}

variable "secret_recovery_window_in_days" {
  description = "Secrets Manager recovery window on delete (0 = immediate delete, allows re-creating the secret with the same name)"
  type        = number
  default     = 7

  validation {
    condition     = var.secret_recovery_window_in_days == 0 || (var.secret_recovery_window_in_days >= 7 && var.secret_recovery_window_in_days <= 30)
    error_message = "secret_recovery_window_in_days must be 0 or between 7 and 30."
  }
}

variable "tags" {
  description = "Additional tags. Required tags (Project, Environment, ManagedBy) always win."
  type        = map(string)
  default     = {}
}
