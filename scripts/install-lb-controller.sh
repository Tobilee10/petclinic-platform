#!/usr/bin/env bash
# Install the AWS Load Balancer Controller on the petclinic EKS cluster with Helm.
# Spec: technical-spec.md#dns-and-ingress, technical-spec.md#irsa-roles. Backlog: PETPLAT-29.
#
# What it does (idempotent, safe to re-run):
#   1. Reads cluster name, controller IRSA role ARN and VPC ID from the environment's Terraform outputs.
#   2. Points kubectl at the cluster (aws eks update-kubeconfig).
#   3. Adds the eks-charts Helm repo.
#   4. Applies the controller CRDs. Helm installs chart CRDs only on first install and never
#      upgrades them, so they are applied explicitly on every run.
#   5. helm upgrade --install into kube-system, with the ServiceAccount bound to the IRSA role
#      and IngressClass "alb" created.
#   6. Waits for the controller rollout and checks the IngressClass.
#
# Usage:
#   scripts/install-lb-controller.sh --env dev --chart-version <version> [--region eu-central-1]
#
# --chart-version is required: the CRDs and the controller are always installed from the same pinned chart.
#
# Requirements: aws CLI (credentials for the target account), kubectl, helm 3,
#               and an applied environment (terraform outputs must exist in state).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLATFORM_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

ENV_NAME=""
REGION="eu-central-1"
CHART_VERSION=""
NAMESPACE="kube-system"
RELEASE="aws-load-balancer-controller"
SERVICE_ACCOUNT="aws-load-balancer-controller"
HELM_REPO_NAME="eks"
HELM_REPO_URL="https://aws.github.io/eks-charts"

die() { echo "error: $*" >&2; exit 1; }

usage() {
  sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --env)           [[ $# -ge 2 ]] || die "--env needs a value"; ENV_NAME="$2"; shift 2 ;;
    --region)        [[ $# -ge 2 ]] || die "--region needs a value"; REGION="$2"; shift 2 ;;
    --chart-version) [[ $# -ge 2 ]] || die "--chart-version needs a value"; CHART_VERSION="$2"; shift 2 ;;
    -h|--help)       usage 0 ;;
    *)               echo "error: unknown argument: $1" >&2; usage 1 ;;
  esac
done

[[ "$ENV_NAME" == "dev" || "$ENV_NAME" == "prod" ]] || die "--env must be dev or prod"
[[ "$REGION" =~ ^[a-z]{2}-[a-z]+-[0-9]$ ]] || die "--region is not a valid AWS region: $REGION"
[[ -n "$CHART_VERSION" ]] || die "--chart-version is required (pin the chart so CRDs and controller match)"

for cmd in aws kubectl helm terraform; do
  command -v "$cmd" >/dev/null 2>&1 || die "'$cmd' not found in PATH"
done

ENV_DIR="${PLATFORM_DIR}/terraform/environments/${ENV_NAME}"
[[ -d "$ENV_DIR" ]] || die "environment directory not found: $ENV_DIR"

# ---------------------------------------------------------------------------
# 1. Values from Terraform outputs (single source of truth for names and ARNs)
# ---------------------------------------------------------------------------
tf_output() { terraform -chdir="$ENV_DIR" output -raw "$1" 2>/dev/null || true; }

CLUSTER_NAME="$(tf_output eks_cluster_name)"
ROLE_ARN="$(tf_output lb_controller_role_arn)"
VPC_ID="$(tf_output vpc_id)"

[[ -n "$CLUSTER_NAME" ]] || die "eks_cluster_name output is empty; apply the ${ENV_NAME} environment first"
[[ -n "$ROLE_ARN" ]]     || die "lb_controller_role_arn output is empty; apply the ${ENV_NAME} environment first"
[[ -n "$VPC_ID" ]]       || die "vpc_id output is empty; apply the ${ENV_NAME} environment first"
[[ "$ROLE_ARN" == arn:aws:iam::*:role/* ]] || die "lb_controller_role_arn is not an IAM role ARN: $ROLE_ARN"

echo "Cluster:        ${CLUSTER_NAME} (${REGION})"
echo "VPC:            ${VPC_ID}"
echo "IRSA role:      ${ROLE_ARN}"
echo "Chart version:  ${CHART_VERSION}"

# ---------------------------------------------------------------------------
# 2. kubectl access
# ---------------------------------------------------------------------------
# Refuse to run against the wrong AWS account: the IRSA role must belong to the account we are logged into.
CALLER_ACCOUNT="$(aws sts get-caller-identity --query Account --output text)"
ROLE_ACCOUNT="$(echo "$ROLE_ARN" | cut -d: -f5)"
[[ "$CALLER_ACCOUNT" == "$ROLE_ACCOUNT" ]] || die "active AWS account ${CALLER_ACCOUNT} does not match the role's account ${ROLE_ACCOUNT}; check your AWS profile"
echo "AWS account:    ${CALLER_ACCOUNT}"

aws eks update-kubeconfig --name "$CLUSTER_NAME" --region "$REGION" >/dev/null
kubectl get --raw /readyz >/dev/null 2>&1 || die "cannot reach the Kubernetes API for ${CLUSTER_NAME}"

# ---------------------------------------------------------------------------
# 3. Helm repo
# ---------------------------------------------------------------------------
helm repo add "$HELM_REPO_NAME" "$HELM_REPO_URL" --force-update >/dev/null
helm repo update "$HELM_REPO_NAME" >/dev/null

# ---------------------------------------------------------------------------
# 4. CRDs (server-side apply so re-runs upgrade them cleanly)
# ---------------------------------------------------------------------------
helm show crds "${HELM_REPO_NAME}/aws-load-balancer-controller" --version "$CHART_VERSION" \
  | kubectl apply --server-side --force-conflicts -f -

# ---------------------------------------------------------------------------
# 5. Controller install / upgrade
# ---------------------------------------------------------------------------
HELM_ARGS=(
  upgrade --install "$RELEASE" "${HELM_REPO_NAME}/aws-load-balancer-controller"
  --namespace "$NAMESPACE"
  --set "clusterName=${CLUSTER_NAME}"
  --set "region=${REGION}"
  --set "vpcId=${VPC_ID}"
  --set "serviceAccount.create=true"
  --set "serviceAccount.name=${SERVICE_ACCOUNT}"
  --set-string "serviceAccount.annotations.eks\.amazonaws\.com/role-arn=${ROLE_ARN}"
  --set "ingressClass=alb"
  --set "createIngressClassResource=true"
  --set "replicaCount=2"
  --wait
  --timeout 5m
)
HELM_ARGS+=(--version "$CHART_VERSION")

helm "${HELM_ARGS[@]}"

# ---------------------------------------------------------------------------
# 6. Verify
# ---------------------------------------------------------------------------
kubectl -n "$NAMESPACE" rollout status deployment/"$SERVICE_ACCOUNT" --timeout=5m

kubectl get ingressclass alb >/dev/null 2>&1 || die "IngressClass 'alb' was not created"

echo
echo "AWS Load Balancer Controller is running in ${NAMESPACE}."
echo "IngressClass: $(kubectl get ingressclass alb -o jsonpath='{.metadata.name} (controller: {.spec.controller})')"
echo "Next: apply k8s/base/ingress/ingress.yaml (after replacing its placeholders)."
