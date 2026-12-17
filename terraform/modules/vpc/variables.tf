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

variable "vpc_cidr" {
  description = "CIDR block for the VPC (dev 10.0.0.0/16, prod 10.1.0.0/16)"
  type        = string

  validation {
    condition     = can(cidrnetmask(var.vpc_cidr))
    error_message = "vpc_cidr must be a valid IPv4 CIDR block."
  }
}

variable "public_subnet_cidrs" {
  description = "CIDR blocks for the two public subnets, one per availability zone"
  type        = list(string)

  validation {
    condition     = length(var.public_subnet_cidrs) == 2 && alltrue([for c in var.public_subnet_cidrs : can(cidrnetmask(c))])
    error_message = "public_subnet_cidrs must contain exactly 2 valid IPv4 CIDR blocks."
  }
}

variable "availability_zones" {
  description = "Availability zones for the public subnets (must match public_subnet_cidrs in order)"
  type        = list(string)

  validation {
    condition     = length(var.availability_zones) == 2 && alltrue([for az in var.availability_zones : can(regex("^[a-z]{2}-[a-z]+-[0-9][a-z]$", az))])
    error_message = "availability_zones must contain exactly 2 zone names such as eu-central-1a."
  }
}

variable "tags" {
  description = "Additional tags merged onto all resources (Project, Environment, ManagedBy come from the provider default_tags)"
  type        = map(string)
  default     = {}
}
