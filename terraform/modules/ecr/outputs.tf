# petclinic-platform: ecr module — outputs

output "repository_urls" {
  description = "Map of service_name → ECR repository URL"
  value       = { for name, repo in aws_ecr_repository.service : name => repo.repository_url }
}

output "repository_arns" {
  description = "Map of service_name → ECR repository ARN"
  value       = { for name, repo in aws_ecr_repository.service : name => repo.arn }
}

output "image_tag_mutability" {
  description = "Effective tag mutability applied to the repositories"
  value       = local.mutability
}
