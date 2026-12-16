# petclinic-platform: secrets module — outputs (technical-spec.md#secrets-management, #irsa-roles)

output "openai_api_key_secret_arn" {
  description = "Secrets Manager ARN of the OpenAI API key (petclinic/{env}/openai-api-key), or null when not created"
  value       = try(aws_secretsmanager_secret.openai_api_key[0].arn, null)
}

output "openai_api_key_secret_name" {
  description = "Secrets Manager name of the OpenAI API key (petclinic/{env}/openai-api-key), or null when not created"
  value       = try(aws_secretsmanager_secret.openai_api_key[0].name, null)
}

output "config_server_git_secret_arn" {
  description = "Secrets Manager ARN of the Config Server Git credentials, or null when not created"
  value       = try(aws_secretsmanager_secret.config_server_git[0].arn, null)
}

output "eso_role_arn" {
  description = "IRSA role ARN for External Secrets Operator. Set as eks.amazonaws.com/role-arn on the external-secrets-sa ServiceAccount."
  value       = aws_iam_role.eso.arn
}
