# petclinic-platform: ecr module
# One private repository per service: {project}-{environment}/{service}
# Spec: technical-spec.md#ecr-container-registry. Backlog: PETPLAT-18, PETPLAT-19.

locals {
  mutability   = coalesce(var.image_tag_mutability, var.environment == "prod" ? "IMMUTABLE" : "MUTABLE")
  force_delete = coalesce(var.force_delete, var.environment != "prod")

  repo_prefix = "${var.project}-${var.environment}"

  # Required tags win over caller-supplied tags (technical-spec.md#general-project-parameters).
  required_tags = {
    Project     = var.project
    Environment = var.environment
    ManagedBy   = "terraform"
  }
}

resource "aws_ecr_repository" "service" {
  for_each = toset(var.service_names)

  name                 = "${local.repo_prefix}/${each.key}"
  image_tag_mutability = local.mutability
  force_delete         = local.force_delete

  image_scanning_configuration {
    scan_on_push = true
  }

  encryption_configuration {
    encryption_type = "AES256"
  }

  tags = merge(var.tags, local.required_tags, {
    Name    = "${local.repo_prefix}/${each.key}"
    Service = each.key
  })
}

resource "aws_ecr_lifecycle_policy" "service" {
  for_each   = aws_ecr_repository.service
  repository = each.value.name

  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Expire untagged images after ${var.untagged_expire_days} days"
        selection = {
          tagStatus   = "untagged"
          countType   = "sinceImagePushed"
          countUnit   = "days"
          countNumber = var.untagged_expire_days
        }
        action = {
          type = "expire"
        }
      },
      {
        rulePriority = 2
        description  = "Keep last ${var.tagged_keep_count} tagged images"
        selection = {
          tagStatus      = "tagged"
          tagPatternList = ["*"]
          countType      = "imageCountMoreThan"
          countNumber    = var.tagged_keep_count
        }
        action = {
          type = "expire"
        }
      }
    ]
  })
}
