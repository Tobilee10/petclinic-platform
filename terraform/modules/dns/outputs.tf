# petclinic-platform: dns module — outputs (technical-spec.md#terraform-modules)

output "zone_id" {
  description = "Route 53 hosted zone ID"
  value       = local.zone_id
}

output "zone_name_servers" {
  description = "NS records to delegate the domain to this hosted zone at the registrar"
  value       = local.zone_name_servers
}

output "name_servers" {
  description = "Alias of zone_name_servers (name used in technical-spec.md#module-dns)"
  value       = local.zone_name_servers
}

output "certificate_arn" {
  description = "ACM certificate ARN for *.{domain_name}, validated (use in the Ingress certificate-arn annotation)"
  value       = aws_acm_certificate_validation.wildcard.certificate_arn
}

output "app_fqdn" {
  description = "Application FQDN (null until the ALB alias record is created)"
  value       = local.create_app_record ? aws_route53_record.app[0].fqdn : null
}
