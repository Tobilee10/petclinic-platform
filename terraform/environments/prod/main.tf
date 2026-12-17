# petclinic-platform: prod environment root module
# Module calls (dns, secrets, observability, karpenter) are added by their epics.

module "vpc" {
  source = "../../modules/vpc"

  project             = var.project
  environment         = var.environment
  vpc_cidr            = "10.1.0.0/16"
  public_subnet_cidrs = ["10.1.1.0/24", "10.1.2.0/24"]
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
  node_min_size       = 2
  node_max_size       = 4
  node_desired_size   = 2
}

module "rds" {
  source = "../../modules/rds"

  project           = var.project
  environment       = var.environment
  subnet_ids        = module.vpc.public_subnet_ids
  security_group_id = module.vpc.rds_sg_id

  # Prod sizing: same free-tier instance as dev (cost, learning project), single-AZ.
  # Final snapshot and 30-day backups per PETPLAT-27 (technical-spec.md RDS table matches).
  instance_class          = "db.t4g.micro"
  allocated_storage       = 20
  max_allocated_storage   = 20
  multi_az                = false
  backup_retention_period = 30
  skip_final_snapshot     = false
  deletion_protection     = false
}

module "ecr" {
  source = "../../modules/ecr"

  project     = var.project
  environment = var.environment

  # Prod: IMMUTABLE tags and force_delete=false (derived from environment in the module).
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
