# petclinic-platform: dev environment root module

output "vpc_id" {
  description = "Dev VPC ID"
  value       = module.vpc.vpc_id
}

output "internet_gateway_id" {
  description = "Dev Internet Gateway ID"
  value       = module.vpc.internet_gateway_id
}

output "public_subnet_ids" {
  description = "Dev public subnet IDs"
  value       = module.vpc.public_subnet_ids
}

output "eks_cluster_sg_id" {
  description = "Dev EKS cluster security group ID"
  value       = module.vpc.eks_cluster_sg_id
}

output "eks_node_sg_id" {
  description = "Dev EKS node security group ID"
  value       = module.vpc.eks_node_sg_id
}

output "rds_sg_id" {
  description = "Dev RDS security group ID"
  value       = module.vpc.rds_sg_id
}

output "alb_sg_id" {
  description = "Dev ALB security group ID"
  value       = module.vpc.alb_sg_id
}

output "eks_cluster_name" {
  description = "Dev EKS cluster name"
  value       = module.eks.cluster_name
}

output "eks_cluster_endpoint" {
  description = "Dev EKS API server endpoint"
  value       = module.eks.cluster_endpoint
}

output "eks_oidc_provider_arn" {
  description = "Dev IAM OIDC provider ARN for IRSA"
  value       = module.eks.oidc_provider_arn
}

output "eks_node_group_name" {
  description = "Dev EKS managed node group name"
  value       = module.eks.node_group_name
}

output "eks_kubeconfig_command" {
  description = "Dev command to configure kubectl for this cluster"
  value       = module.eks.kubeconfig_command
}

output "eks_cluster_ca_certificate" {
  description = "Dev EKS cluster CA certificate (base64)"
  value       = module.eks.cluster_ca_certificate
}

output "eks_oidc_provider_url" {
  description = "Dev EKS OIDC issuer URL"
  value       = module.eks.oidc_provider_url
}

output "rds_endpoint" {
  description = "Dev RDS MySQL endpoint hostname"
  value       = module.rds.endpoint
}

output "rds_port" {
  description = "Dev RDS MySQL port"
  value       = module.rds.port
}

output "rds_db_instance_id" {
  description = "Dev RDS DB instance identifier"
  value       = module.rds.db_instance_id
}

output "rds_secret_arn" {
  description = "Dev Secrets Manager ARN for RDS credentials (petclinic/dev/rds-credentials)"
  value       = module.rds.secret_arn
}

output "ecr_repository_urls" {
  description = "Dev ECR repository URLs keyed by service name"
  value       = module.ecr.repository_urls
}

output "ecr_repository_arns" {
  description = "Dev ECR repository ARNs keyed by service name"
  value       = module.ecr.repository_arns
}

output "dns_zone_id" {
  description = "Dev Route 53 hosted zone ID"
  value       = module.dns.zone_id
}

output "dns_zone_name_servers" {
  description = "Dev hosted zone NS records (delegate the domain to these at the registrar)"
  value       = module.dns.zone_name_servers
}

output "dns_certificate_arn" {
  description = "Dev validated ACM certificate ARN for *.{domain}"
  value       = module.dns.certificate_arn
}

output "dns_app_fqdn" {
  description = "Dev application FQDN (null until the ALB alias record exists)"
  value       = module.dns.app_fqdn
}

output "lb_controller_role_arn" {
  description = "Dev IRSA role ARN for the AWS Load Balancer Controller"
  value       = module.eks.lb_controller_role_arn
}

output "openai_api_key_secret_arn" {
  description = "Dev Secrets Manager ARN for the OpenAI API key (petclinic/dev/openai-api-key)"
  value       = module.secrets.openai_api_key_secret_arn
}

output "eso_role_arn" {
  description = "Dev IRSA role ARN for External Secrets Operator (annotate external-secrets-sa with it)"
  value       = module.secrets.eso_role_arn
}

output "github_actions_role_arn" {
  description = "IAM role ARN for the GitHub secret AWS_ROLE_ARN (application repo build workflow)"
  value       = module.github_oidc.github_actions_role_arn
}
