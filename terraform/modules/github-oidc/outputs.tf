# petclinic-platform: github-oidc module outputs (technical-spec.md#github-secrets)

output "oidc_provider_arn" {
  description = "ARN of the GitHub Actions OIDC provider"
  value       = aws_iam_openid_connect_provider.github.arn
}

output "github_actions_role_arn" {
  description = "Role ARN for the GitHub secret AWS_ROLE_ARN (aws-actions/configure-aws-credentials)"
  value       = aws_iam_role.github_actions.arn
}

output "github_subject" {
  description = "OIDC subject the role trusts (repo:{owner}/{repo}:ref:refs/heads/{branch})"
  value       = local.app_subject
}
