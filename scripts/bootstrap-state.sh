#!/usr/bin/env bash

set -euo pipefail

#
# bootstrap-state.sh — One-time creation of the Terraform remote state backend
#
# Creates (idempotently):
#   - S3 bucket petclinic-terraform-state-<account-id>
#       versioning enabled, SSE-S3 (AES256), all four public access blocks on
#   - DynamoDB table petclinic-terraform-locks (partition key LockID, String)
#
# Run once before `terraform init`. Safe to re-run: existing resources are
# reconciled to the desired settings rather than recreated.
#
# Usage:
#   ./scripts/bootstrap-state.sh                  # region eu-central-1
#   ./scripts/bootstrap-state.sh --region eu-central-1
#
# Requires: aws CLI v2, credentials with s3:*/dynamodb:* on the state resources
# (sts:GetCallerIdentity for the account ID).
#

REGION="eu-central-1"
PROJECT="petclinic"
LOCK_TABLE="petclinic-terraform-locks"

usage() {
  echo "Usage: $0 [--region <aws-region>]"
  echo "  --region  AWS region for the state bucket and lock table (default: eu-central-1)"
  exit "${1:-0}"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --region)
      [[ $# -ge 2 && -n "$2" ]] || { echo "Error: --region requires a value" >&2; usage 1; }
      REGION="$2"
      shift 2
      ;;
    -h|--help)
      usage 0
      ;;
    *)
      echo "Error: unknown argument '$1'" >&2
      usage 1
      ;;
  esac
done

command -v aws >/dev/null 2>&1 || { echo "Error: 'aws' not found in PATH" >&2; exit 1; }

ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
BUCKET="${PROJECT}-terraform-state-${ACCOUNT_ID}"
# Tags: Project + ManagedBy are required on every resource. The state backend is
# shared by dev and prod, so Environment is "shared"; it is created by this script,
# not by Terraform, so ManagedBy records that.
TAG_PROJECT="Key=Project,Value=${PROJECT}"
TAG_ENV="Key=Environment,Value=shared"
TAG_MANAGED="Key=ManagedBy,Value=bootstrap-script"

echo "Account: ${ACCOUNT_ID}"
echo "Region:  ${REGION}"
echo "Bucket:  ${BUCKET}"
echo "Table:   ${LOCK_TABLE}"
echo ""

# ---------------------------------------------------------------------------
# S3 state bucket
# ---------------------------------------------------------------------------
echo "==> S3 bucket"
create_args=(s3api create-bucket --bucket "${BUCKET}" --region "${REGION}")
# us-east-1 must NOT specify a LocationConstraint; every other region must.
if [[ "${REGION}" != "us-east-1" ]]; then
  create_args+=(--create-bucket-configuration "LocationConstraint=${REGION}")
fi

if create_out="$(aws "${create_args[@]}" 2>&1)"; then
  echo "    created"
else
  if grep -q -E 'BucketAlreadyOwnedByYou' <<<"${create_out}"; then
    echo "    already exists (owned by this account)"
  else
    echo "${create_out}" >&2
    exit 1
  fi
fi

echo "    enforcing versioning"
aws s3api put-bucket-versioning \
  --bucket "${BUCKET}" \
  --versioning-configuration Status=Enabled

echo "    enforcing SSE-S3 (AES256)"
aws s3api put-bucket-encryption \
  --bucket "${BUCKET}" \
  --server-side-encryption-configuration \
  '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"},"BucketKeyEnabled":false}]}'

echo "    enforcing public access block (all 4 settings)"
aws s3api put-public-access-block \
  --bucket "${BUCKET}" \
  --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true

echo "    applying tags"
aws s3api put-bucket-tagging \
  --bucket "${BUCKET}" \
  --tagging "TagSet=[{Key=Project,Value=${PROJECT}},{Key=Environment,Value=shared},{Key=ManagedBy,Value=bootstrap-script}]"

# ---------------------------------------------------------------------------
# DynamoDB lock table
# ---------------------------------------------------------------------------
echo "==> DynamoDB lock table"
if aws dynamodb describe-table --table-name "${LOCK_TABLE}" --region "${REGION}" >/dev/null 2>&1; then
  echo "    already exists"
else
  aws dynamodb create-table \
    --region "${REGION}" \
    --table-name "${LOCK_TABLE}" \
    --attribute-definitions AttributeName=LockID,AttributeType=S \
    --key-schema AttributeName=LockID,KeyType=HASH \
    --billing-mode PAY_PER_REQUEST \
    --sse-specification Enabled=true \
    --tags "${TAG_PROJECT}" "${TAG_ENV}" "${TAG_MANAGED}" >/dev/null
  echo "    created, waiting for ACTIVE"
  aws dynamodb wait table-exists --region "${REGION}" --table-name "${LOCK_TABLE}"
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
echo "Bootstrap complete. Next step:"
echo "  cd terraform/environments/<dev|prod>"
echo "  terraform init -backend-config=\"bucket=${BUCKET}\""
