# petclinic-platform: GitHub Actions OIDC federation (PETPLAT-52, technical-spec.md#oidc-federation-no-long-lived-credentials).
# The application repo's build workflow assumes petclinic-github-actions-role with a short-lived token.
# No access keys exist for CI. Trust is limited to one repository and one branch.

locals {
  tags = merge(var.tags, {
    Project     = var.project
    Environment = var.environment
    ManagedBy   = "terraform"
  })

  github_issuer_host = "token.actions.githubusercontent.com"
  # Immutable subject (used when the repo has "use immutable subject" enabled in its OIDC settings):
  # repo:{owner}@{owner_id}/{repo}@{repo_id}:ref:refs/heads/{branch}
  # Without the IDs, the legacy format repo:{owner}/{repo}:ref:refs/heads/{branch} is used.
  app_subject = (
    var.github_owner_id != null && var.github_repo_id != null
    ? "repo:${var.github_owner}@${var.github_owner_id}/${var.app_repository}@${var.github_repo_id}:ref:refs/heads/${var.app_branch}"
    : "repo:${var.github_owner}/${var.app_repository}:ref:refs/heads/${var.app_branch}"
  )
  ecr_repo_arns = [
    for prefix in var.ecr_repository_prefixes :
    "arn:aws:ecr:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:repository/${prefix}/*"
  ]
}

data "aws_region" "current" {}

data "aws_caller_identity" "current" {}

data "tls_certificate" "github" {
  url = "https://${local.github_issuer_host}"
}

# Account-wide provider: one per AWS account. Created here because dev is the first environment.
resource "aws_iam_openid_connect_provider" "github" {
  url             = "https://${local.github_issuer_host}"
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = [data.tls_certificate.github.certificates[0].sha1_fingerprint]

  tags = local.tags
}

data "aws_iam_policy_document" "github_assume" {
  statement {
    sid     = "GitHubActionsAppBuild"
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.github_issuer_host}:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.github_issuer_host}:sub"
      values   = [local.app_subject]
    }
  }
}

resource "aws_iam_role" "github_actions" {
  name               = "petclinic-github-actions-role"
  description        = "Assumed by the application repo build workflow to push images to ECR (no other permissions)"
  assume_role_policy = data.aws_iam_policy_document.github_assume.json
  tags               = local.tags
}

# ECR push only. ecr:GetAuthorizationToken does not support resource-level permissions and must use "*";
# every other action is limited to the petclinic repositories.
data "aws_iam_policy_document" "ecr_push" {
  statement {
    sid       = "EcrLogin"
    effect    = "Allow"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid    = "EcrPushPetclinicRepositories"
    effect = "Allow"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:PutImage",
      "ecr:InitiateLayerUpload",
      "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload",
    ]
    resources = local.ecr_repo_arns
  }
}

resource "aws_iam_policy" "ecr_push" {
  name        = "petclinic-github-actions-ecr-push"
  description = "ECR push for the application build workflow (${join(", ", var.ecr_repository_prefixes)})"
  policy      = data.aws_iam_policy_document.ecr_push.json
  tags        = local.tags
}

resource "aws_iam_role_policy_attachment" "ecr_push" {
  role       = aws_iam_role.github_actions.name
  policy_arn = aws_iam_policy.ecr_push.arn
}
