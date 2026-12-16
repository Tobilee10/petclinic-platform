#!/usr/bin/env bash
# Validate the Petclinic Helm chart for every service and environment (PETPLAT-110).
#
# For each service x {dev, prod}:
#   1. helm lint --strict with helm-values/{service}.yaml + helm-values/{env}.yaml
#   2. helm template with the same values
#   3. kubectl apply --dry-run=client on the rendered output (no cluster changes)
#   4. checks: one Deployment named after the service; HPA and PDB only where enabled;
#      no HPA and no PDB in dev; prod replicas match helm-values/prod.yaml.
#
# Usage:
#   scripts/validate-helm.sh                 # all 8 services, dev and prod
#   scripts/validate-helm.sh customers-service
#
# Requirements: helm 3, kubectl (step 3 needs a reachable cluster for API discovery; nothing is applied).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLATFORM_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
CHART="${PLATFORM_DIR}/helm/petclinic-service"
VALUES_DIR="${PLATFORM_DIR}/helm-values"

ALL_SERVICES=(config-server discovery-server api-gateway customers-service visits-service vets-service genai-service admin-server)
ENVIRONMENTS=(dev prod)

die() { echo "error: $*" >&2; exit 1; }

for cmd in helm kubectl python3; do
  command -v "$cmd" >/dev/null 2>&1 || die "'$cmd' not found in PATH"
done

if [[ $# -gt 0 ]]; then
  SERVICES=("$@")
else
  SERVICES=("${ALL_SERVICES[@]}")
fi
for s in "${SERVICES[@]}"; do
  [[ -f "${VALUES_DIR}/${s}.yaml" ]] || die "no values file for service: ${s}"
done

WORK_DIR="$(mktemp -d)"
trap 'rm -rf -- "$WORK_DIR"' EXIT

FAILURES=0
PASSED=0

fail() { echo "  FAIL: $*"; FAILURES=$((FAILURES + 1)); }

# Checks the rendered YAML for one service and environment.
check_rendered() {
  local file="$1" svc="$2" env="$3"
  python3 - "$file" "$svc" "$env" "$VALUES_DIR" <<'PYEOF'
import sys, yaml
path, svc, env, values_dir = sys.argv[1:5]
docs = [d for d in yaml.safe_load_all(open(path)) if d]
kinds = {}
for d in docs:
    kinds.setdefault(d["kind"], []).append(d)
errors = []

deps = kinds.get("Deployment", [])
if len(deps) != 1 or deps[0]["metadata"]["name"] != svc:
    errors.append(f"expected one Deployment named {svc}, got {[d['metadata']['name'] for d in deps]}")
for kind in ("Service", "ServiceAccount", "ConfigMap"):
    names = [d["metadata"]["name"] for d in kinds.get(kind, [])]
    if names != [svc]:
        errors.append(f"expected one {kind} named {svc}, got {names}")

ns = {d["metadata"].get("namespace") for d in docs}
if ns != {f"petclinic-{env}"}:
    errors.append(f"namespace should be petclinic-{env}, got {ns}")

hpas = kinds.get("HorizontalPodAutoscaler", [])
pdbs = kinds.get("PodDisruptionBudget", [])
if env == "dev" and (hpas or pdbs):
    errors.append("dev must not render HPA or PDB")

if deps:
    spec = deps[0]["spec"]
    if env == "prod" and hpas:
        if "replicas" in spec:
            errors.append("HPA-managed Deployment should not set spec.replicas")
    elif "replicas" not in spec:
        errors.append("Deployment without HPA must set spec.replicas")
    # Probes and security context on every container and init container.
    c = spec["template"]["spec"]["containers"][0]
    for probe in ("startupProbe", "readinessProbe", "livenessProbe"):
        if probe not in c:
            errors.append(f"missing {probe}")
    for container in c, *spec["template"]["spec"].get("initContainers", []):
        sc = container.get("securityContext", {})
        if sc.get("runAsNonRoot") is not True or sc.get("runAsUser") != 1000:
            errors.append(f"{container['name']}: runAsNonRoot/runAsUser missing")
        if sc.get("allowPrivilegeEscalation") is not False or sc.get("capabilities", {}).get("drop") != ["ALL"]:
            errors.append(f"{container['name']}: privilege escalation or capabilities not locked down")
        if container.get("imagePullPolicy") != "Always":
            errors.append(f"{container['name']}: imagePullPolicy must be Always")

if env == "prod":
    import re
    prod = yaml.safe_load(open(f"{values_dir}/prod.yaml"))
    want = prod.get("serviceOverrides", {}).get(svc, {})
    if deps and "replicas" in deps[0]["spec"] and deps[0]["spec"]["replicas"] != want.get("replicaCount"):
        errors.append(f"replicas {deps[0]['spec']['replicas']} != prod.yaml {want.get('replicaCount')}")
    hpa_enabled = want.get("autoscaling", {}).get("enabled", False)
    if hpa_enabled != bool(hpas):
        errors.append(f"HPA rendered={bool(hpas)} but prod.yaml enabled={hpa_enabled}")
    pdb_enabled = want.get("podDisruptionBudget", {}).get("enabled", False)
    if pdb_enabled != bool(pdbs):
        errors.append(f"PDB rendered={bool(pdbs)} but prod.yaml enabled={pdb_enabled}")

if errors:
    print("\n".join("  FAIL: " + e for e in errors))
    sys.exit(1)
PYEOF
}

for env in "${ENVIRONMENTS[@]}"; do
  for svc in "${SERVICES[@]}"; do
    echo "== ${svc} (${env})"
    values=(-f "${VALUES_DIR}/${svc}.yaml" -f "${VALUES_DIR}/${env}.yaml")
    out="${WORK_DIR}/${svc}-${env}.yaml"

    if ! helm lint "$CHART" "${values[@]}" --strict >"${WORK_DIR}/lint.log" 2>&1; then
      fail "helm lint"; sed 's/^/    /' "${WORK_DIR}/lint.log" | tail -5
      continue
    fi
    if ! helm template "$svc" "$CHART" "${values[@]}" >"$out" 2>"${WORK_DIR}/template.log"; then
      fail "helm template"; sed 's/^/    /' "${WORK_DIR}/template.log" | tail -5
      continue
    fi
    if ! kubectl apply --dry-run=client -f "$out" >"${WORK_DIR}/dryrun.log" 2>&1; then
      fail "kubectl apply --dry-run=client"; sed 's/^/    /' "${WORK_DIR}/dryrun.log" | tail -5
      continue
    fi
    if ! check_rendered "$out" "$svc" "$env"; then
      FAILURES=$((FAILURES + 1))
      continue
    fi
    PASSED=$((PASSED + 1))
    echo "  ok"
  done
done

echo
echo "passed: ${PASSED}  failed: ${FAILURES}  (services: ${#SERVICES[@]}, environments: ${#ENVIRONMENTS[@]})"
[[ "$FAILURES" -eq 0 ]] || exit 1
