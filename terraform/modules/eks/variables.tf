variable "project" {
  description = "Project name used in resource names and tags"
  type        = string
  default     = "petclinic"
}

variable "environment" {
  description = "Deployment environment (dev or prod). Cluster name is petclinic-{environment}."
  type        = string

  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "environment must be either \"dev\" or \"prod\"."
  }
}

variable "cluster_version" {
  description = "Kubernetes version for the EKS control plane and managed add-on compatibility"
  type        = string
  default     = "1.37"

  validation {
    condition     = can(regex("^1\\.3[5-9]$", var.cluster_version))
    error_message = "cluster_version must be 1.35 or newer (1.29 and 1.32-1.34 are not supported for new clusters)."
  }
}

variable "subnet_ids" {
  description = "Subnet IDs for the control plane ENIs and worker nodes (public subnets, one per AZ)"
  type        = list(string)

  validation {
    condition     = length(var.subnet_ids) >= 2
    error_message = "subnet_ids must contain at least 2 subnets in different AZs."
  }
}

variable "cluster_sg_id" {
  description = "EKS cluster (control plane) security group ID from the vpc module"
  type        = string
}

variable "node_sg_id" {
  description = "EKS worker node security group ID from the vpc module"
  type        = string
}

variable "public_access_cidrs" {
  description = "CIDR blocks allowed to reach the public API server endpoint. Required, no default. Set your own IP/32 in the gitignored terraform.tfvars (technical-spec.md#eks-cluster)."
  type        = list(string)

  validation {
    condition     = length(var.public_access_cidrs) > 0 && alltrue([for c in var.public_access_cidrs : can(cidrnetmask(c))])
    error_message = "public_access_cidrs must be a non-empty list of valid IPv4 CIDR blocks."
  }

  validation {
    condition     = !contains(var.public_access_cidrs, "0.0.0.0/0")
    error_message = "public_access_cidrs must not contain 0.0.0.0/0. Use your own IP/32."
  }
}

variable "manage_account_ebs_encryption_default" {
  description = "Enable account-wide default EBS encryption in this region. Account-level setting: set true in exactly one environment per account (dev), false elsewhere."
  type        = bool
  default     = false
}

variable "log_retention_days" {
  description = "Retention in days for the EKS control plane CloudWatch log group"
  type        = number
  default     = 30
}

variable "node_instance_types" {
  description = "Instance types for the managed node group. Must be ARM64 (Graviton) to match linux/arm64 images."
  type        = list(string)
  default     = ["t4g.small"]
}

variable "node_ami_type" {
  description = "AMI type for managed nodes. AL2 AMIs are unavailable for Kubernetes 1.33+, so Amazon Linux 2023 ARM64 is used."
  type        = string
  default     = "AL2023_ARM_64_STANDARD"

  validation {
    condition     = var.node_ami_type == "AL2023_ARM_64_STANDARD"
    error_message = "node_ami_type must be AL2023_ARM_64_STANDARD (nodes are Graviton/ARM64)."
  }
}

variable "node_min_size" {
  description = "Minimum node count in the managed node group"
  type        = number
  default     = 2

  validation {
    condition     = var.node_min_size >= 1
    error_message = "node_min_size must be at least 1."
  }
}

variable "node_max_size" {
  description = "Maximum node count in the managed node group"
  type        = number
  default     = 4
}

variable "node_desired_size" {
  description = "Desired node count in the managed node group (must be between min and max)"
  type        = number
  default     = 2
}

variable "node_disk_size" {
  description = "Root EBS volume size in GB for each node (encrypted gp3). 20 GB fits the 30 GB EBS free tier."
  type        = number
  default     = 20

  validation {
    condition     = var.node_disk_size >= 20 && var.node_disk_size <= 100
    error_message = "node_disk_size must be between 20 and 100 GB."
  }
}

variable "node_taints" {
  description = "Taints applied to every node in the managed node group"
  type = list(object({
    key    = string
    value  = string
    effect = string
  }))
  default = []

  validation {
    condition     = alltrue([for t in var.node_taints : contains(["NO_SCHEDULE", "NO_EXECUTE", "PREFER_NO_SCHEDULE"], t.effect)])
    error_message = "Each taint effect must be NO_SCHEDULE, NO_EXECUTE, or PREFER_NO_SCHEDULE."
  }
}

variable "addon_versions" {
  description = "Pinned EKS managed add-on versions for Kubernetes 1.29 (never latest). Upgrade by changing these values; see docs/eks-access-and-addons.md."
  type        = map(string)
  default = {
    "coredns"            = "v1.14.7-eksbuild.35"
    "kube-proxy"         = "v1.37.0-eksbuild.39"
    "vpc-cni"            = "v1.22.4-eksbuild.14"
    "aws-ebs-csi-driver" = "v1.69.0-eksbuild.1"
  }
}

variable "additional_access_entries" {
  description = "Extra IAM principals (users or roles) granted cluster access. Key is a label; policy_arn is an EKS access policy such as arn:aws:eks::aws:cluster-access-policy/AmazonEKSViewPolicy."
  type = map(object({
    principal_arn = string
    policy_arn    = string
  }))
  default = {}
}

variable "tags" {
  description = "Additional tags merged onto all resources (Project, Environment, ManagedBy are always set)"
  type        = map(string)
  default     = {}
}
