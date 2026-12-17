#!/usr/bin/env bash
# Authenticate Docker to the petclinic ECR private registry.
# Usage: scripts/ecr-login.sh [--region <region>]
# Default region: eu-central-1. Works on macOS and Linux (POSIX tools only).
set -euo pipefail

REGION="eu-central-1"

usage() {
  echo "Usage: $0 [--region <region>]" >&2
  exit "${1:-0}"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --region)
      [[ $# -ge 2 && -n "$2" ]] || { echo "error: --region requires a value" >&2; usage 1; }
      REGION="$2"
      shift 2
      ;;
    -h|--help)
      usage 0
      ;;
    *)
      echo "error: unknown argument: $1" >&2
      usage 1
      ;;
  esac
done

for cmd in aws docker; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "error: '$cmd' not found in PATH" >&2; exit 1; }
done

ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
REGISTRY="${ACCOUNT_ID}.dkr.ecr.${REGION}.amazonaws.com"

echo "Logging in to ${REGISTRY} ..."
aws ecr get-login-password --region "${REGION}" \
  | docker login --username AWS --password-stdin "${REGISTRY}"
