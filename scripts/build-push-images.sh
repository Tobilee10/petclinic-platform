#!/usr/bin/env bash
# Build the 8 Petclinic service images for linux/arm64 and push them to ECR.
#
# Maven builds the JARs (no buildDocker profile). Each JAR is exploded with Spring Boot
# layertools on the host, then docker buildx builds a linux/arm64 image from
# docker/Dockerfile.runtime and pushes it straight to ECR.
#
# Usage:
#   scripts/build-push-images.sh --app-dir <path-to-spring-petclinic-microservices> \
#       [--env dev|prod] [--version v1.0.0] [--region eu-central-1] [--expected-account-id <id>]
#
# Requirements: java 17, docker with buildx, aws CLI with credentials for the target account.
# The app directory is never modified: build outputs go to a temporary staging area.
# Tags pushed per image: --version (e.g. v1.0.0) and the short git SHA of the app commit.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLATFORM_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

ENV_NAME="dev"
VERSION="v1.0.0"
REGION="eu-central-1"
EXPECTED_ACCOUNT_ID="${EXPECTED_ACCOUNT_ID:-}"
APP_DIR=""
BUILDER_NAME="petclinic-arm64"

# service_name:port (technical-spec.md#service-inventory). Port is runtime metadata only.
SERVICES=(
  "config-server:8888"
  "discovery-server:8761"
  "api-gateway:8080"
  "customers-service:8081"
  "visits-service:8082"
  "vets-service:8083"
  "genai-service:8084"
  "admin-server:9090"
)

usage() {
  sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}

die() { echo "error: $*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --app-dir)    [[ $# -ge 2 ]] || die "--app-dir needs a value"; APP_DIR="$2"; shift 2 ;;
    --env)        [[ $# -ge 2 ]] || die "--env needs a value"; ENV_NAME="$2"; shift 2 ;;
    --version)    [[ $# -ge 2 ]] || die "--version needs a value"; VERSION="$2"; shift 2 ;;
    --region)     [[ $# -ge 2 ]] || die "--region needs a value"; REGION="$2"; shift 2 ;;
    --expected-account-id) [[ $# -ge 2 ]] || die "--expected-account-id needs a value"; EXPECTED_ACCOUNT_ID="$2"; shift 2 ;;
    -h|--help)    usage 0 ;;
    *)            echo "error: unknown argument: $1" >&2; usage 1 ;;
  esac
done

[[ "$ENV_NAME" == "dev" || "$ENV_NAME" == "prod" ]] || die "--env must be dev or prod"
[[ "$VERSION" =~ ^[A-Za-z0-9_][A-Za-z0-9._-]{0,127}$ ]] || die "--version is not a valid image tag: $VERSION"
[[ "$REGION" =~ ^[a-z]{2}-[a-z]+-[0-9]$ ]] || die "--region is not a valid AWS region: $REGION"
[[ -n "$APP_DIR" ]] || die "--app-dir is required"
[[ -d "$APP_DIR/.git" || -f "$APP_DIR/mvnw" ]] || die "--app-dir does not look like the app repo: $APP_DIR"
APP_DIR="$(cd "$APP_DIR" && pwd)"

for cmd in java docker aws git; do
  command -v "$cmd" >/dev/null 2>&1 || die "'$cmd' not found in PATH"
done
docker buildx version >/dev/null 2>&1 || die "docker buildx is not available"

# Build from a clean clone at HEAD so the image tag matches a commit and the app repo is untouched.
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/petclinic-build.XXXXXX")"
REGISTRY=""
cleanup() {
  rm -rf "$WORK_DIR"
  # Do not leave the ECR token in ~/.docker/config.json after the run.
  [[ -n "$REGISTRY" ]] && docker logout "$REGISTRY" >/dev/null 2>&1 || true
}
trap cleanup EXIT
BUILD_SRC="${WORK_DIR}/src"
git clone -q --no-hardlinks "$APP_DIR" "$BUILD_SRC"
SHA="$(git -C "$BUILD_SRC" rev-parse --short=7 HEAD)"
echo "Building app commit ${SHA} for ${ENV_NAME} (version tag ${VERSION})"

# Maven runs repo-supplied code: keep AWS credentials out of its environment.
(cd "$BUILD_SRC" && env -u AWS_ACCESS_KEY_ID -u AWS_SECRET_ACCESS_KEY -u AWS_SESSION_TOKEN -u AWS_PROFILE ./mvnw -B -q clean package -DskipTests)

ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
if [[ -n "$EXPECTED_ACCOUNT_ID" && "$ACCOUNT_ID" != "$EXPECTED_ACCOUNT_ID" ]]; then
  die "AWS account ${ACCOUNT_ID} does not match expected ${EXPECTED_ACCOUNT_ID}"
fi
REGISTRY="${ACCOUNT_ID}.dkr.ecr.${REGION}.amazonaws.com"

# Fail before pushing anything if a tag already exists (prod tags are IMMUTABLE;
# partial pushes would leave a mixed image set).
for entry in "${SERVICES[@]}"; do
  svc="${entry%%:*}"
  for tag in "$VERSION" "$SHA"; do
    if aws ecr describe-images --region "$REGION" --repository-name "petclinic-${ENV_NAME}/${svc}" \
         --image-ids "imageTag=${tag}" >/dev/null 2>&1; then
      die "tag ${tag} already exists in petclinic-${ENV_NAME}/${svc}; choose a new --version"
    fi
  done
done

"${SCRIPT_DIR}/ecr-login.sh" --region "$REGION"

if ! docker buildx inspect "$BUILDER_NAME" >/dev/null 2>&1; then
  docker buildx create --name "$BUILDER_NAME" --driver docker-container --use >/dev/null
else
  docker buildx use "$BUILDER_NAME"
fi

for entry in "${SERVICES[@]}"; do
  svc="${entry%%:*}"
  port="${entry##*:}"
  repo="${REGISTRY}/petclinic-${ENV_NAME}/${svc}"

  jars=( "$BUILD_SRC/spring-petclinic-${svc}/target/spring-petclinic-${svc}-"*.jar )
  [[ -f "${jars[0]}" ]] || die "no JAR found for ${svc} after Maven build"
  jar="${jars[0]}"

  stage="${WORK_DIR}/stage-${svc}"
  mkdir -p "$stage"
  cp "$jar" "${stage}/application.jar"
  (cd "$stage" && java -Djarmode=layertools -jar application.jar extract >/dev/null)
  rm -f "${stage}/application.jar"

  echo "==> ${svc}: linux/arm64 -> ${repo}:${VERSION}, ${repo}:${SHA}"
  docker buildx build \
    --platform linux/arm64 \
    --file "${PLATFORM_DIR}/docker/Dockerfile.runtime" \
    --build-arg "EXPOSED_PORT=${port}" \
    --tag "${repo}:${VERSION}" \
    --tag "${repo}:${SHA}" \
    --provenance=false \
    --push \
    "$stage"
done

echo "Done. Pushed 8 images to ${REGISTRY}/petclinic-${ENV_NAME}/ with tags ${VERSION} and ${SHA}."
