# petclinic-platform: rds module
# MySQL 8.0 instance shared by customers, visits and vets (one `petclinic` database).
# Spec: technical-spec.md#rds-database, #secrets-management. Backlog: PETPLAT-22, PETPLAT-23.

locals {
  name_prefix = "${var.project}-${var.environment}"

  # Required tags win over caller-supplied tags (technical-spec.md#general-project-parameters).
  tags = merge(var.tags, {
    Project     = var.project
    Environment = var.environment
    ManagedBy   = "terraform"
  })
}

# ---------------------------------------------------------------------------
# Credentials (PETPLAT-23)
# ---------------------------------------------------------------------------

resource "random_password" "master" {
  length  = 24
  special = true
  # Restrict to characters that need no escaping in JDBC URLs, shell, or JSON.
  override_special = "!#$%&*()-_=+[]{}:?"
}

resource "aws_secretsmanager_secret" "rds_credentials" {
  name                    = "${var.project}/${var.environment}/rds-credentials"
  description             = "RDS MySQL master credentials for ${local.name_prefix}-mysql (JSON: username, password)"
  kms_key_id              = null # AWS managed key aws/secretsmanager (technical-spec.md#secrets-management)
  recovery_window_in_days = var.secret_recovery_window_in_days

  tags = local.tags
}

resource "aws_secretsmanager_secret_version" "rds_credentials" {
  secret_id = aws_secretsmanager_secret.rds_credentials.id
  secret_string = jsonencode({
    username = var.master_username
    password = random_password.master.result
  })
}

# ---------------------------------------------------------------------------
# Networking (PETPLAT-22)
# ---------------------------------------------------------------------------

resource "aws_db_subnet_group" "this" {
  name        = "${local.name_prefix}-mysql-subnets"
  description = "Subnets for ${local.name_prefix} RDS MySQL"
  subnet_ids  = var.subnet_ids

  tags = merge(local.tags, { Name = "${local.name_prefix}-mysql-subnets" })
}

# ---------------------------------------------------------------------------
# Parameter group: utf8mb4 (technical-spec.md#parameter-group)
# ---------------------------------------------------------------------------

resource "aws_db_parameter_group" "this" {
  name        = "${local.name_prefix}-mysql80-params"
  family      = "mysql8.0"
  description = "utf8mb4 character set for ${local.name_prefix} RDS MySQL"

  parameter {
    name  = "character_set_server"
    value = "utf8mb4"
  }

  parameter {
    name  = "collation_server"
    value = "utf8mb4_unicode_ci"
  }

  tags = merge(local.tags, { Name = "${local.name_prefix}-mysql80-params" })
}

# ---------------------------------------------------------------------------
# Instance (PETPLAT-22)
# ---------------------------------------------------------------------------

resource "aws_db_instance" "this" {
  identifier = "${local.name_prefix}-mysql"

  engine         = "mysql"
  engine_version = var.engine_version
  instance_class = var.instance_class

  db_name  = var.db_name
  username = var.master_username
  password = random_password.master.result

  allocated_storage     = var.allocated_storage
  max_allocated_storage = var.max_allocated_storage
  storage_type          = "gp2"
  storage_encrypted     = true # AWS default KMS key

  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [var.security_group_id]
  parameter_group_name   = aws_db_parameter_group.this.name
  publicly_accessible    = false # Reachable only from the node SG on 3306

  multi_az                = var.multi_az
  backup_retention_period = var.backup_retention_period
  copy_tags_to_snapshot   = true
  skip_final_snapshot     = var.skip_final_snapshot
  # Unique per instance creation so repeated destroy/re-create cycles never collide.
  # timestamp() is evaluated once, at create; ignore_changes stops it drifting on every plan.
  final_snapshot_identifier = var.skip_final_snapshot ? null : "${local.name_prefix}-mysql-final-${formatdate("YYYYMMDDhhmmss", timestamp())}"
  deletion_protection       = var.deletion_protection

  auto_minor_version_upgrade = true

  tags = merge(local.tags, { Name = "${local.name_prefix}-mysql" })

  lifecycle {
    ignore_changes = [final_snapshot_identifier]
  }
}
