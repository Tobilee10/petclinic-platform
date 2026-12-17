# petclinic-platform: dns module
# Route 53 hosted zone, wildcard ACM certificate (DNS validation), and the ALB alias record.
# Spec: technical-spec.md#dns-and-ingress. Backlog: PETPLAT-28, PETPLAT-31.

check "alb_inputs_paired" {
  assert {
    condition     = (var.alb_dns_name == null) == (var.alb_zone_id == null)
    error_message = "alb_dns_name and alb_zone_id must be set together (or both left null)."
  }
}

locals {
  # Required tags win over caller-supplied tags (technical-spec.md#general-project-parameters).
  tags = merge(var.tags, {
    Project     = var.project
    Environment = var.environment
    ManagedBy   = "terraform"
  })

  create_app_record = var.app_record_name != null && var.alb_dns_name != null && var.alb_zone_id != null

  zone_id           = data.aws_route53_zone.existing.zone_id
  zone_name_servers = data.aws_route53_zone.existing.name_servers
}

# ---------------------------------------------------------------------------
# Hosted zone (PETPLAT-28)
# ---------------------------------------------------------------------------

# The zone already exists: Route 53 Registrar created it when the domain was registered,
# and the registrar delegates to it. This module reads it and manages records inside it.
data "aws_route53_zone" "existing" {
  name         = var.domain_name
  private_zone = false
}

# # Creating a new hosted zone is disabled on purpose.
# # A zone created here would not be reached by the registrar's NS delegation, so DNS and
# # certificate validation would fail. Keep the existing zone and read it with the data source above.
# #
# # data "aws_route53_zone" "existing" {  (see above)
# # resource "aws_route53_zone" "this" {
# #   name    = var.domain_name
# #   comment = "${var.project} ${var.environment} public hosted zone"
# #   tags    = local.tags
# # }

# ---------------------------------------------------------------------------
# Wildcard certificate in eu-central-1 (same region as the ALB), DNS-validated
# ---------------------------------------------------------------------------

resource "aws_acm_certificate" "wildcard" {
  domain_name       = "*.${var.domain_name}"
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }

  tags = local.tags
}

resource "aws_route53_record" "cert_validation" {
  for_each = {
    for dvo in aws_acm_certificate.wildcard.domain_validation_options : dvo.domain_name => {
      name   = dvo.resource_record_name
      record = dvo.resource_record_value
      type   = dvo.resource_record_type
    }
  }

  zone_id         = local.zone_id
  name            = each.value.name
  type            = each.value.type
  records         = [each.value.record]
  ttl             = 60
  allow_overwrite = true
}

resource "aws_acm_certificate_validation" "wildcard" {
  certificate_arn         = aws_acm_certificate.wildcard.arn
  validation_record_fqdns = [for r in aws_route53_record.cert_validation : r.fqdn]

  timeouts {
    create = "30m"
  }
}

# ---------------------------------------------------------------------------
# Application record: A alias to the ALB (PETPLAT-31)
# Created only once the Ingress has provisioned the ALB and its DNS name is passed in.
# ---------------------------------------------------------------------------

resource "aws_route53_record" "app" {
  count = local.create_app_record ? 1 : 0

  zone_id = local.zone_id
  name    = "${var.app_record_name}.${var.domain_name}"
  type    = "A"

  alias {
    name                   = var.alb_dns_name
    zone_id                = var.alb_zone_id
    evaluate_target_health = true
  }
}
