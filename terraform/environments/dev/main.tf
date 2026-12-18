# petclinic-platform: dev environment root module
# Module calls (observability, karpenter) are added by their epics.

module "vpc" {
  source = "../../modules/vpc"

  project             = var.project
  environment         = var.environment
  vpc_cidr            = "10.0.0.0/16"
  public_subnet_cidrs = ["10.0.1.0/24", "10.0.2.0/24"]
  availability_zones  = ["eu-central-1a", "eu-central-1b"]
}

module "eks" {
  source = "../../modules/eks"

  project             = var.project
  environment         = var.environment
  subnet_ids          = module.vpc.public_subnet_ids
  cluster_sg_id       = module.vpc.eks_cluster_sg_id
  node_sg_id          = module.vpc.eks_node_sg_id
  public_access_cidrs = var.eks_public_access_cidrs

  node_instance_types = ["t4g.small"]
  node_min_size       = 4
  node_max_size       = 7
  node_desired_size   = 4

  manage_account_ebs_encryption_default = true
}

module "rds" {
  source = "../../modules/rds"

  project           = var.project
  environment       = var.environment
  subnet_ids        = module.vpc.public_subnet_ids
  security_group_id = module.vpc.rds_sg_id

  # Dev sizing: free tier, single-AZ, no final snapshot, 7-day backups (technical-spec.md#rds-database).
  instance_class          = "db.t4g.micro"
  allocated_storage       = 20
  max_allocated_storage   = 20
  multi_az                = false
  backup_retention_period = 7
  skip_final_snapshot     = true
  deletion_protection     = false

  # Dev only: delete the credentials secret immediately so destroy/re-apply does not hit the 7-day recovery window.
  secret_recovery_window_in_days = 0
}

module "ecr" {
  source = "../../modules/ecr"

  project     = var.project
  environment = var.environment

  # Dev: MUTABLE tags, force_delete allowed (derived from environment in the module).
  service_names = [
    "config-server",
    "discovery-server",
    "api-gateway",
    "customers-service",
    "visits-service",
    "vets-service",
    "genai-service",
    "admin-server",
  ]
}

module "secrets" {
  source = "../../modules/secrets"

  project     = var.project
  environment = var.environment

  # OpenAI secret is optional (see variables.tf). Ephemeral value goes straight into a write-only argument.
  create_openai_api_key = var.create_openai_api_key
  openai_api_key        = var.openai_api_key

  # Exact ARN of the RDS credentials secret; ESO may read only this and the OpenAI secret.
  rds_secret_arn = module.rds.secret_arn

  # IRSA trust for External Secrets Operator (PETPLAT-37).
  oidc_provider_arn = module.eks.oidc_provider_arn
  oidc_provider_url = module.eks.oidc_provider_url

  # Dev only: immediate deletion so destroy/re-apply does not hit the 7-day recovery window.
  secret_recovery_window_in_days = 0
}

module "dns" {
  source = "../../modules/dns"

  project         = var.project
  environment     = var.environment
  domain_name     = var.domain_name
  app_record_name = "petclinic-${var.environment}"
  alb_dns_name    = var.alb_dns_name
  alb_zone_id     = var.alb_zone_id
}

module "github_oidc" {
  source = "../../modules/github-oidc"

  project     = var.project
  environment = var.environment

  # Derived from `git -C ../spring-petclinic-microservices remote get-url origin`
  # (https://github.com/Tobilee10/spring-petclinic-microservices.git).
  github_owner = "Tobilee10"
  # Immutable OIDC subject IDs for the app repo (owner 173629115, repo 1462253073).
  github_owner_id = 173629115
  github_repo_id  = 1462253073
}
