# petclinic-platform: dns module — inputs (technical-spec.md#dns-and-ingress, #terraform-modules)
# Backlog: PETPLAT-28 (zone + certificate), PETPLAT-31 (ALB alias record).

variable "project" {
  description = "Project name used in tags"
  type        = string
  default     = "petclinic"

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]{0,30}[a-z0-9])?$", var.project))
    error_message = "project must be lowercase letters, digits and hyphens (max 32 chars)."
  }
}

variable "environment" {
  description = "Deployment environment (dev or prod)"
  type        = string

  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "environment must be either \"dev\" or \"prod\"."
  }
}

variable "domain_name" {
  description = "Domain name for the Route 53 hosted zone (e.g. example.com). The wildcard certificate covers *.{domain_name}. Delegate the zone's NS records at your registrar before apply, or certificate validation will wait until it times out."
  type        = string

  validation {
    condition     = can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,63}$", var.domain_name))
    error_message = "domain_name must be a lowercase DNS domain such as example.com."
  }
}

variable "app_record_name" {
  description = "Subdomain label for the application A record, e.g. petclinic-dev (creates petclinic-dev.{domain_name}). Null disables the record."
  type        = string
  default     = null

  validation {
    condition     = var.app_record_name == null || can(regex("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$", var.app_record_name))
    error_message = "app_record_name must be a single DNS label (lowercase letters, digits, hyphens)."
  }
}

variable "alb_dns_name" {
  description = "DNS name of the ALB created by the AWS Load Balancer Controller (from the Ingress status). Null until the ALB exists; the alias record is created only when both alb_dns_name and alb_zone_id are set."
  type        = string
  default     = null
}

variable "alb_zone_id" {
  description = "Canonical hosted zone ID of the ALB. It is per load balancer, not a fixed value: read it with `aws elbv2 describe-load-balancers --query 'LoadBalancers[].CanonicalHostedZoneId'`. Null until the ALB exists."
  type        = string
  default     = null
}

variable "tags" {
  description = "Additional tags. Required tags (Project, Environment, ManagedBy) always win."
  type        = map(string)
  default     = {}
}
