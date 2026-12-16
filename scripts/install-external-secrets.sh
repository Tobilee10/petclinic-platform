#!/usr/bin/env bash
# Install External Secrets Operator (ESO) on the petclinic EKS cluster and wire it to AWS Secrets Manager.
# Spec: technical-spec.md#secrets-management, #irsa-roles. Backlog: PETPLAT-34 (install), PETPLAT-35/36 (ExternalSecrets).
#
# What it does (idempotent, safe to re-run):
#   1. Reads cluster name and the ESO IRSA role ARN from the environment's Terraform outputs (errors are not hidden).
#   2. Refuses to run unless the active AWS account owns the IRSA role. Prod asks for confirmation.
#   3. Points kubectl at the cluster (aws eks update-kubeconfig).
#   4. Downloads the pinned ESO chart, verifies its SHA-256 against the value recorded below, and renders it
#      with `helm template` (CRDs + controller; ServiceAccount external-secrets-sa annotated with the IRSA role).
#      The render is applied with `kubectl apply --server-side`. Helm is only a renderer: no Helm release exists.
#   5. Waits for the ESO deployments and CRDs.
#   6. Applies the environment overlay: k8s/overlays/{env}/external-secrets (ClusterSecretStore + ExternalSecrets).
#   7. Waits for the ClusterSecretStore and each ExternalSecret to be Ready, then checks the K8s Secrets exist.
#
# Usage:
#   scripts/install-external-secrets.sh --env dev --chart-version 2.15.0
#
# Adding a chart version: download it, run `sha256sum`, and add the digest to CHART_SHA256 below.
# Adding a new secret later: see docs/secrets-management.md.
#
# Requirements: aws CLI (credentials for the target account), kubectl, helm 3, terraform,
#               and an applied environment (terraform outputs must exist in state).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLATFORM_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Must match the region in k8s/base/external-secrets/cluster-secret-store.yaml.
REGION="eu-central-1"
ESO_NAMESPACE="external-secrets"
SERVICE_ACCOUNT="external-secrets-sa"
HELM_REPO_NAME="external-secrets"
HELM_REPO_URL="https://charts.external-secrets.io"
CHART_NAME="external-secrets"
RELEASE="external-secrets"

# SHA-256 of the chart tarball (external-secrets-<version>.tgz), recorded when the version was first pinned.
declare -A CHART_SHA256=(
  ["2.15.0"]="ed94d41cc67e392ea45e370345eb491b0fdc21387f1aaaefcf8e2e6c85089e1d"
)

ENV_NAME=""
CHART_VERSION=""
TMP_DIR=""

die() { echo "error: $*" >&2; exit 1; }

usage() {
  sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

cleanup() { [[ -n "$TMP_DIR" && -d "$TMP_DIR" ]] && rm -rf -- "$TMP_DIR"; }
trap cleanup EXIT

while [[ $# -gt 0 ]]; do
  case "$1" in
    --env)           [[ $# -ge 2 ]] || die "--env needs a value"; ENV_NAME="$2"; shift 2 ;;
    --chart-version) [[ $# -ge 2 ]] || die "--chart-version needs a value"; CHART_VERSION="$2"; shift 2 ;;
    -h|--help)       usage 0 ;;
    *)               echo "error: unknown argument: $1" >&2; usage 1 ;;
  esac
done

[[ "$ENV_NAME" == "dev" || "$ENV_NAME" == "prod" ]] || die "--env must be dev or prod"
[[ -n "$CHART_VERSION" ]] || die "--chart-version is required"
[[ -n "${CHART_SHA256[$CHART_VERSION]:-}" ]] || die "chart version ${CHART_VERSION} has no recorded SHA-256 in this script (see header)"

for cmd in aws kubectl helm terraform sha256sum; do
  command -v "$cmd" >/dev/null 2>&1 || die "'$cmd' not found in PATH"
done

ENV_DIR="${PLATFORM_DIR}/terraform/environments/${ENV_NAME}"
OVERLAY_DIR="${PLATFORM_DIR}/k8s/overlays/${ENV_NAME}/external-secrets"
APP_NAMESPACE="petclinic-${ENV_NAME}"
[[ -d "$ENV_DIR" ]]     || die "environment directory not found: $ENV_DIR"
[[ -d "$OVERLAY_DIR" ]] || die "overlay not found: $OVERLAY_DIR"

# ---------------------------------------------------------------------------
# 1. Values from Terraform outputs (failures surface; nothing is silenced)
# ---------------------------------------------------------------------------
tf_output() { terraform -chdir="$ENV_DIR" output -raw "$1"; }

CLUSTER_NAME="$(tf_output eks_cluster_name)"
ROLE_ARN="$(tf_output eso_role_arn)"

[[ -n "$CLUSTER_NAME" ]] || die "eks_cluster_name output is empty; apply the ${ENV_NAME} environment first"
[[ -n "$ROLE_ARN" ]]     || die "eso_role_arn output is empty; apply the ${ENV_NAME} environment first"
[[ "$ROLE_ARN" == arn:aws:iam::*:role/* ]] || die "eso_role_arn is not an IAM role ARN: $ROLE_ARN"

echo "Environment:    ${ENV_NAME} (namespace ${APP_NAMESPACE})"
echo "Cluster:        ${CLUSTER_NAME} (${REGION})"
echo "IRSA role:      ${ROLE_ARN}"
echo "Chart version:  ${CHART_VERSION}"

# ---------------------------------------------------------------------------
# 2. Account guard, confirmation for prod, kubectl access
# ---------------------------------------------------------------------------
CALLER_ACCOUNT="$(aws sts get-caller-identity --query Account --output text)"
ROLE_ACCOUNT="$(echo "$ROLE_ARN" | cut -d: -f5)"
[[ "$CALLER_ACCOUNT" == "$ROLE_ACCOUNT" ]] || die "active AWS account ${CALLER_ACCOUNT} does not match the role's account ${ROLE_ACCOUNT}; check your AWS profile"
echo "AWS account:    ${CALLER_ACCOUNT}"

if [[ "$ENV_NAME" == "prod" ]]; then
  read -r -p "Target is PROD (cluster ${CLUSTER_NAME}, account ${CALLER_ACCOUNT}). Type 'prod' to continue: " answer
  [[ "$answer" == "prod" ]] || die "aborted"
fi

aws eks update-kubeconfig --name "$CLUSTER_NAME" --region "$REGION" >/dev/null
kubectl get --raw /readyz >/dev/null 2>&1 || die "cannot reach the Kubernetes API for ${CLUSTER_NAME}"
kubectl get namespace "$APP_NAMESPACE" >/dev/null 2>&1 || die "namespace ${APP_NAMESPACE} does not exist; create it first (k8s/base/namespaces.yaml)"

# ---------------------------------------------------------------------------
# 3. Verified chart download, then render and apply
# ---------------------------------------------------------------------------
TMP_DIR="$(mktemp -d)"

helm repo add "$HELM_REPO_NAME" "$HELM_REPO_URL" --force-update >/dev/null
helm repo update "$HELM_REPO_NAME" >/dev/null
helm pull "${HELM_REPO_NAME}/${CHART_NAME}" --version "$CHART_VERSION" --destination "$TMP_DIR" >/dev/null

CHART_TGZ="${TMP_DIR}/${CHART_NAME}-${CHART_VERSION}.tgz"
[[ -f "$CHART_TGZ" ]] || die "chart download failed: $CHART_TGZ not found"
ACTUAL_SHA256="$(sha256sum "$CHART_TGZ" | cut -d' ' -f1)"
[[ "$ACTUAL_SHA256" == "${CHART_SHA256[$CHART_VERSION]}" ]] || die "SHA-256 mismatch for ${CHART_NAME} ${CHART_VERSION}: expected ${CHART_SHA256[$CHART_VERSION]}, got ${ACTUAL_SHA256}"
echo "Chart SHA-256:  verified"

kubectl create namespace "$ESO_NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -

helm template "$RELEASE" "$CHART_TGZ" \
  --namespace "$ESO_NAMESPACE" \
  --set installCRDs=true \
  --set serviceAccount.create=true \
  --set serviceAccount.name="$SERVICE_ACCOUNT" \
  --set-string "serviceAccount.annotations.eks\.amazonaws\.com/role-arn=${ROLE_ARN}" \
  | kubectl apply --server-side -n "$ESO_NAMESPACE" -f -

# ---------------------------------------------------------------------------
# 4. Wait for ESO to be running
# ---------------------------------------------------------------------------
kubectl -n "$ESO_NAMESPACE" wait --for=condition=Available deployment --all --timeout=5m
kubectl wait --for=condition=Established crd/clustersecretstores.external-secrets.io --timeout=2m
kubectl wait --for=condition=Established crd/externalsecrets.external-secrets.io --timeout=2m

# ---------------------------------------------------------------------------
# 5. Environment overlay: ClusterSecretStore + ExternalSecrets
# ---------------------------------------------------------------------------
kubectl apply -k "$OVERLAY_DIR"
kubectl wait --for=condition=Ready clustersecretstore/aws-secrets-manager --timeout=2m

# ExternalSecrets applied by the overlay. openai-api-key is added here once its overlay entry exists.
SYNCED_SECRETS=(rds-credentials)
for name in "${SYNCED_SECRETS[@]}"; do
  kubectl -n "$APP_NAMESPACE" wait --for=condition=Ready "externalsecret/${name}" --timeout=3m
  kubectl -n "$APP_NAMESPACE" get secret "$name" >/dev/null
  echo "synced:         ${APP_NAMESPACE}/${name}"
done

echo
echo "External Secrets Operator ${CHART_VERSION} is running in ${ESO_NAMESPACE}; ${ENV_NAME} secrets are synced."
