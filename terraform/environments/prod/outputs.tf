# petclinic-platform: prod environment root module

output "vpc_id" {
  description = "Prod VPC ID"
  value       = module.vpc.vpc_id
}

output "public_subnet_ids" {
  description = "Prod public subnet IDs"
  value       = module.vpc.public_subnet_ids
}

output "eks_cluster_sg_id" {
  description = "Prod EKS cluster security group ID"
  value       = module.vpc.eks_cluster_sg_id
}

output "eks_node_sg_id" {
  description = "Prod EKS node security group ID"
  value       = module.vpc.eks_node_sg_id
}

output "rds_sg_id" {
  description = "Prod RDS security group ID"
  value       = module.vpc.rds_sg_id
}

output "alb_sg_id" {
  description = "Prod ALB security group ID"
  value       = module.vpc.alb_sg_id
}

output "eks_cluster_name" {
  description = "Prod EKS cluster name"
  value       = module.eks.cluster_name
}

output "eks_cluster_endpoint" {
  description = "Prod EKS API server endpoint"
  value       = module.eks.cluster_endpoint
}

output "eks_oidc_provider_arn" {
  description = "Prod IAM OIDC provider ARN for IRSA"
  value       = module.eks.oidc_provider_arn
}

output "eks_node_group_name" {
  description = "Prod EKS managed node group name"
  value       = module.eks.node_group_name
}

output "eks_kubeconfig_command" {
  description = "Prod command to configure kubectl for this cluster"
  value       = module.eks.kubeconfig_command
}

output "eks_cluster_ca_certificate" {
  description = "Prod EKS cluster CA certificate (base64)"
  value       = module.eks.cluster_ca_certificate
}

output "eks_oidc_provider_url" {
  description = "Prod EKS OIDC issuer URL"
  value       = module.eks.oidc_provider_url
}

output "ecr_repository_urls" {
  description = "Prod ECR repository URLs keyed by service name"
  value       = module.ecr.repository_urls
}

output "ecr_repository_arns" {
  description = "Prod ECR repository ARNs keyed by service name"
  value       = module.ecr.repository_arns
}

output "rds_endpoint" {
  description = "Prod RDS MySQL endpoint hostname"
  value       = module.rds.endpoint
}

output "rds_port" {
  description = "Prod RDS MySQL port"
  value       = module.rds.port
}

output "rds_db_instance_id" {
  description = "Prod RDS DB instance identifier"
  value       = module.rds.db_instance_id
}

output "rds_secret_arn" {
  description = "Prod Secrets Manager ARN for RDS credentials (petclinic/prod/rds-credentials)"
  value       = module.rds.secret_arn
}
