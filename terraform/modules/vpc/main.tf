# VPC module — all-public subnet design (ADR-0001, technical-spec.md#vpc-network-design)
# No NAT Gateway, no private subnets, no VPC endpoints. Security groups are the perimeter
# (technical-spec.md#security-groups).

locals {
  name_prefix = "${var.project}-${var.environment}"

  common_tags = {
    Project     = var.project
    Environment = var.environment
    ManagedBy   = "terraform"
  }

  tags = merge(local.common_tags, var.tags)

  # One public subnet per AZ, keyed by the AZ name so subnet identity does not depend on list order.
  public_subnets = {
    for i, az in var.availability_zones : az => {
      cidr   = var.public_subnet_cidrs[i]
      suffix = substr(az, length(az) - 1, 1) # eu-central-1a -> a 
    }
  }
}

# ---------------------------------------------------------------------------
# VPC, subnets, internet gateway, routing
# ---------------------------------------------------------------------------

resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = merge(local.tags, {
    Name = "${local.name_prefix}-vpc"
  })
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id

  tags = merge(local.tags, {
    Name = "${local.name_prefix}-igw"
  })
}

resource "aws_subnet" "public" {
  for_each = local.public_subnets

  vpc_id                  = aws_vpc.this.id
  cidr_block              = each.value.cidr
  availability_zone       = each.key
  map_public_ip_on_launch = true

  tags = merge(local.tags, {
    Name                                         = "${local.name_prefix}-public-${each.value.suffix}"
    "kubernetes.io/cluster/${local.name_prefix}" = "shared"
    "kubernetes.io/role/elb"                     = "1"
  })
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id

  tags = merge(local.tags, {
    Name = "${local.name_prefix}-public-rt"
  })
}

resource "aws_route" "public_internet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this.id
}

resource "aws_route_table_association" "public" {
  for_each = aws_subnet.public

  subnet_id      = each.value.id
  route_table_id = aws_route_table.public.id
}

# Lock down the VPC's default security group: no rules, so nothing that lands in it
# by accident gets the default self-referencing allow-all rules.
resource "aws_default_security_group" "this" {
  vpc_id = aws_vpc.this.id

  tags = merge(local.tags, {
    Name = "${local.name_prefix}-default-sg-locked"
  })
}

# ---------------------------------------------------------------------------
# Security groups
#
# Rules are separate resources (aws_vpc_security_group_*_rule) because the cluster
# and node groups reference each other; inline rules would create a dependency cycle.
# ---------------------------------------------------------------------------

resource "aws_security_group" "eks_cluster" {
  name        = "${local.name_prefix}-eks-cluster-sg"
  description = "EKS control plane: accepts 443 from worker nodes"
  vpc_id      = aws_vpc.this.id

  tags = merge(local.tags, {
    Name = "${local.name_prefix}-eks-cluster-sg"
  })
}

resource "aws_security_group" "eks_node" {
  name        = "${local.name_prefix}-eks-node-sg"
  description = "EKS worker nodes: cluster/node traffic, NodePort and health checks from ALB"
  vpc_id      = aws_vpc.this.id

  tags = merge(local.tags, {
    Name = "${local.name_prefix}-eks-node-sg"
  })
}

resource "aws_security_group" "rds" {
  name        = "${local.name_prefix}-rds-sg"
  description = "RDS MySQL: 3306 from EKS nodes only"
  vpc_id      = aws_vpc.this.id

  tags = merge(local.tags, {
    Name = "${local.name_prefix}-rds-sg"
  })
}

resource "aws_security_group" "alb" {
  name        = "${local.name_prefix}-alb-sg"
  description = "ALB: HTTP/HTTPS from internet, forwards to EKS nodes"
  vpc_id      = aws_vpc.this.id

  tags = merge(local.tags, {
    Name = "${local.name_prefix}-alb-sg"
  })
}

# --- EKS cluster SG ----------------------------------------------------------

resource "aws_vpc_security_group_ingress_rule" "eks_cluster_api_from_nodes" {
  security_group_id            = aws_security_group.eks_cluster.id
  referenced_security_group_id = aws_security_group.eks_node.id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  description                  = "API server access from worker nodes"

  tags = merge(local.tags, { Name = "${local.name_prefix}-eks-cluster-ingress-443-from-nodes" })
}

resource "aws_vpc_security_group_egress_rule" "eks_cluster_all" {
  security_group_id = aws_security_group.eks_cluster.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
  description       = "Control plane outbound (webhooks, node communication)"

  tags = merge(local.tags, { Name = "${local.name_prefix}-eks-cluster-egress-all" })
}

# --- EKS node SG -------------------------------------------------------------

resource "aws_vpc_security_group_ingress_rule" "eks_node_from_cluster" {
  security_group_id            = aws_security_group.eks_node.id
  referenced_security_group_id = aws_security_group.eks_cluster.id
  ip_protocol                  = "-1"
  description                  = "All traffic from EKS cluster SG"

  tags = merge(local.tags, { Name = "${local.name_prefix}-eks-node-ingress-all-from-cluster" })
}

resource "aws_vpc_security_group_ingress_rule" "eks_node_from_self" {
  security_group_id            = aws_security_group.eks_node.id
  referenced_security_group_id = aws_security_group.eks_node.id
  ip_protocol                  = "-1"
  description                  = "Inter-node communication (pod-to-pod across nodes)"

  tags = merge(local.tags, { Name = "${local.name_prefix}-eks-node-ingress-all-self" })
}

resource "aws_vpc_security_group_ingress_rule" "eks_node_kubelet_from_cluster" {
  security_group_id            = aws_security_group.eks_node.id
  referenced_security_group_id = aws_security_group.eks_cluster.id
  ip_protocol                  = "tcp"
  from_port                    = 10250
  to_port                      = 10250
  description                  = "Kubelet API from cluster SG (per spec; also covered by the all-from-cluster rule)"

  tags = merge(local.tags, { Name = "${local.name_prefix}-eks-node-ingress-kubelet-from-cluster" })
}

resource "aws_vpc_security_group_ingress_rule" "eks_node_nodeport_from_alb" {
  security_group_id            = aws_security_group.eks_node.id
  referenced_security_group_id = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = 30000
  to_port                      = 32767
  description                  = "NodePort services from ALB"

  tags = merge(local.tags, { Name = "${local.name_prefix}-eks-node-ingress-nodeport-from-alb" })
}

# Not in technical-spec.md's node table, but the ALB health-check egress rule (8080)
# requires the nodes to accept 8080 from the ALB, or health checks will fail.
resource "aws_vpc_security_group_ingress_rule" "eks_node_healthcheck_from_alb" {
  security_group_id            = aws_security_group.eks_node.id
  referenced_security_group_id = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = 8080
  to_port                      = 8080
  description                  = "ALB health checks to nodes/pods on 8080"

  tags = merge(local.tags, { Name = "${local.name_prefix}-eks-node-ingress-healthcheck-from-alb" })
}

resource "aws_vpc_security_group_egress_rule" "eks_node_all" {
  security_group_id = aws_security_group.eks_node.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
  description       = "Worker node outbound (ECR pulls, AWS APIs via IGW, control plane)"

  tags = merge(local.tags, { Name = "${local.name_prefix}-eks-node-egress-all" })
}

# --- RDS SG ------------------------------------------------------------------
# No egress rules: RDS never initiates outbound connections. Terraform removes the
# default allow-all egress rule when the group is created without one.

resource "aws_vpc_security_group_ingress_rule" "rds_mysql_from_nodes" {
  security_group_id            = aws_security_group.rds.id
  referenced_security_group_id = aws_security_group.eks_node.id
  ip_protocol                  = "tcp"
  from_port                    = 3306
  to_port                      = 3306
  description                  = "MySQL from EKS worker nodes only"

  tags = merge(local.tags, { Name = "${local.name_prefix}-rds-ingress-3306-from-nodes" })
}

# --- ALB SG ------------------------------------------------------------------

resource "aws_vpc_security_group_ingress_rule" "alb_http_from_internet" {
  security_group_id = aws_security_group.alb.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  description       = "HTTP from internet"

  tags = merge(local.tags, { Name = "${local.name_prefix}-alb-ingress-80" })
}

resource "aws_vpc_security_group_ingress_rule" "alb_https_from_internet" {
  security_group_id = aws_security_group.alb.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  description       = "HTTPS from internet"

  tags = merge(local.tags, { Name = "${local.name_prefix}-alb-ingress-443" })
}

resource "aws_vpc_security_group_egress_rule" "alb_nodeport_to_nodes" {
  security_group_id            = aws_security_group.alb.id
  referenced_security_group_id = aws_security_group.eks_node.id
  ip_protocol                  = "tcp"
  from_port                    = 30000
  to_port                      = 32767
  description                  = "Forward to NodePort targets on worker nodes"

  tags = merge(local.tags, { Name = "${local.name_prefix}-alb-egress-nodeport-to-nodes" })
}

resource "aws_vpc_security_group_egress_rule" "alb_healthcheck_to_nodes" {
  security_group_id            = aws_security_group.alb.id
  referenced_security_group_id = aws_security_group.eks_node.id
  ip_protocol                  = "tcp"
  from_port                    = 8080
  to_port                      = 8080
  description                  = "Health checks to worker nodes"

  tags = merge(local.tags, { Name = "${local.name_prefix}-alb-egress-healthcheck-to-nodes" })
}
