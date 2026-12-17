# petclinic-platform: rds module — outputs (technical-spec.md#terraform-modules)

output "endpoint" {
  description = "RDS endpoint hostname (use in jdbc:mysql://{endpoint}:3306/petclinic)"
  value       = aws_db_instance.this.address
}

output "port" {
  description = "RDS MySQL port"
  value       = aws_db_instance.this.port
}

output "db_instance_id" {
  description = "RDS DB instance identifier"
  value       = aws_db_instance.this.identifier
}

output "db_name" {
  description = "Shared application database name"
  value       = aws_db_instance.this.db_name
}

output "secret_arn" {
  description = "Secrets Manager ARN of the RDS credentials secret (consumed by External Secrets Operator)"
  value       = aws_secretsmanager_secret.rds_credentials.arn
}

output "secret_name" {
  description = "Secrets Manager name of the RDS credentials secret (petclinic/{env}/rds-credentials)"
  value       = aws_secretsmanager_secret.rds_credentials.name
}
