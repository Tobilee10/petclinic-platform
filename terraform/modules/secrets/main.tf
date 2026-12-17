# petclinic-platform: secrets module
# Non-RDS application secrets (PETPLAT-33) and the External Secrets Operator IRSA role (PETPLAT-37).
# Spec: technical-spec.md#secrets-management, #irsa-roles.
# RDS credentials are owned by the rds module (PETPLAT-23) and are NOT created here.
#
# Secret values are passed as ephemeral variables into write-only arguments (*_wo). They are sent to
# Secrets Manager on apply but are never written to Terraform state or saved plan files.
# To rotate a value, change the value and bump the matching *_version variable.

locals {
  # Required tags win over caller-supplied tags (technical-spec.md#general-project-parameters).
  tags = merge(var.tags, {
    Project     = var.project
    Environment = var.environment
    ManagedBy   = "terraform"
  })

  # Secret name prefix: petclinic/{env}/... (technical-spec.md#secrets-management)
  secret_prefix = "${var.project}/${var.environment}"

  # OIDC issuer host without scheme, used as the IRSA condition key prefix.
  oidc_issuer_host = replace(var.oidc_provider_url, "https://", "")

  # Exact secret ARNs the ESO role may read (least privilege: no prefix wildcards).
  eso_readable_secret_arns = concat(
    [var.rds_secret_arn],
    [for s in aws_secretsmanager_secret.openai_api_key : s.arn],
    [for s in aws_secretsmanager_secret.config_server_git : s.arn],
  )
}

# ---------------------------------------------------------------------------
# Secrets (PETPLAT-33)
# Encryption: AWS managed key aws/secretsmanager (kms_key_id = null), per technical-spec.md#secrets-management.
# ---------------------------------------------------------------------------

resource "aws_secretsmanager_secret" "openai_api_key" {
  count = var.create_openai_api_key ? 1 : 0

  name                    = "${local.secret_prefix}/openai-api-key"
  description             = "OpenAI API key for genai-service (${var.environment}). Synced to K8s by External Secrets Operator."
  kms_key_id              = null
  recovery_window_in_days = var.secret_recovery_window_in_days

  tags = local.tags
}

resource "aws_secretsmanager_secret_version" "openai_api_key" {
  count = var.create_openai_api_key ? 1 : 0

  secret_id                = aws_secretsmanager_secret.openai_api_key[0].id
  secret_string_wo         = var.openai_api_key
  secret_string_wo_version = var.openai_api_key_version
}

# Optional: Config Server Git credentials. Created only when create_config_server_git is true.
resource "aws_secretsmanager_secret" "config_server_git" {
  count = var.create_config_server_git ? 1 : 0

  name                    = "${local.secret_prefix}/config-server/git-credentials"
  description             = "Git backend credentials for config-server (${var.environment}). JSON: username, password."
  kms_key_id              = null
  recovery_window_in_days = var.secret_recovery_window_in_days

  tags = local.tags
}

resource "aws_secretsmanager_secret_version" "config_server_git" {
  count = var.create_config_server_git ? 1 : 0

  secret_id = aws_secretsmanager_secret.config_server_git[0].id
  secret_string_wo = jsonencode({
    username = var.config_server_git_username
    password = var.config_server_git_password
  })
  secret_string_wo_version = var.config_server_git_version
}

# ---------------------------------------------------------------------------
# IRSA role for External Secrets Operator (PETPLAT-37, technical-spec.md#irsa-roles)
# Trust is scoped to the external-secrets/external-secrets-sa ServiceAccount only.
# Permissions are scoped to the exact secrets this environment's ESO syncs (no prefix wildcards).
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "eso_assume" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [var.oidc_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_issuer_host}:sub"
      values   = ["system:serviceaccount:${var.eso_namespace}:${var.eso_service_account_name}"]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_issuer_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "eso_read" {
  statement {
    sid    = "ReadSyncedSecrets"
    effect = "Allow"
    actions = [
      "secretsmanager:GetSecretValue",
      "secretsmanager:DescribeSecret",
    ]
    resources = local.eso_readable_secret_arns
  }
}

resource "aws_iam_policy" "eso_read" {
  name        = "${var.project}-${var.environment}-eso-read-policy"
  description = "Read-only access to the secrets synced by External Secrets Operator (${var.environment})"
  policy      = data.aws_iam_policy_document.eso_read.json
  tags        = local.tags
}

resource "aws_iam_role" "eso" {
  name               = "petclinic-${var.environment}-eso-role"
  description        = "IRSA role for External Secrets Operator (${var.environment})"
  assume_role_policy = data.aws_iam_policy_document.eso_assume.json
  tags               = local.tags
}

resource "aws_iam_role_policy_attachment" "eso_read" {
  role       = aws_iam_role.eso.name
  policy_arn = aws_iam_policy.eso_read.arn
}
