# Kubernetes Base Manifests and Environment Overlays

**Last Updated:** 2026-12-16

**Purpose:** Describes the application base manifests in `k8s/base/` and the dev and prod overlays in `k8s/overlays/`, and lists the environment settings that become Helm values in E-16 (`helm-values/dev.yaml`, `helm-values/prod.yaml`). Backlog: PETPLAT-38 to PETPLAT-47. Spec: [Kubernetes Manifests](technical-spec.md#kubernetes-manifests), [Kubernetes Overlays](technical-spec.md#kubernetes-overlays).

## Table of Contents

1. [Layout](#layout)
2. [What every Deployment gets](#what-every-deployment-gets)
3. [Startup order](#startup-order)
4. [Dev settings](#dev-settings)
5. [Prod settings](#prod-settings)
6. [Placeholders to replace](#placeholders-to-replace)
7. [Apply](#apply)

## Layout

```
k8s/base/namespaces.yaml                 petclinic-dev and petclinic-prod (PSA: enforce baseline, warn restricted)
k8s/base/<service>/                      serviceaccount, configmap, deployment, service (+ kustomization.yaml)
k8s/overlays/{dev,prod}/apps/            namespace, image, replica, datasource and HPA settings (prod only)
k8s/overlays/{dev,prod}/external-secrets/ ClusterSecretStore and ExternalSecrets (see secrets-management.md)
k8s/overlays/{dev,prod}/observability/ kustomize overlay for the monitoring stack (ADR-0012 for the FluentBit exception)
```

Base files are environment-agnostic and must be applied through an overlay, not directly.

## What every Deployment gets

- **Probes:** startupProbe on `/actuator/health` for every service (period 10s, failureThreshold 30, so Spring Boot gets up to 5 minutes). readinessProbe on `/actuator/health/readiness` and livenessProbe on `/actuator/health/liveness` (period 15s for liveness). Config Server uses `/actuator/health` for all three, as the story requires.
- **Resources:** 128Mi/512Mi memory; CPU 100m/500m (API Gateway 200m/1000m).
- **Security context:** pod `runAsNonRoot`, `runAsUser: 1000`, `fsGroup: 1000`, `seccompProfile: RuntimeDefault`. Container `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]`, `readOnlyRootFilesystem: false` (Spring Boot writes to `/tmp`).
- **Image pull:** `imagePullPolicy: Always` on every container, including init containers.
- **Identity:** a dedicated ServiceAccount with `automountServiceAccountToken: false`. No service calls the Kubernetes API.
- **Labels:** `app.kubernetes.io/name`, `part-of=petclinic`, `managed-by=kustomize`, `component`.

## Startup order

Init containers use `busybox:1.36` and poll the health endpoint until it returns success:

| Service | Waits for |
|---------|-----------|
| config-server | nothing |
| discovery-server | config-server:8888 |
| api-gateway, customers-service, vets-service, genai-service, admin-server | config-server:8888, discovery-server:8761 |
| visits-service | config-server:8888, discovery-server:8761, customers-service:8081 |

## Dev settings

Namespace `petclinic-dev`. Every service runs one replica, with no HPA and no PDB. Resource values are the base values. The RDS endpoint for the three database services is set in the overlay.

| Service | Replicas | HPA | Notes |
|---------|----------|-----|-------|
| config-server | 1 | — | |
| discovery-server | 1 | — | |
| api-gateway | 1 | — | Ingress target (`api-gateway:8080`) |
| customers-service | 1 | — | `docker,mysql` profile |
| visits-service | 1 | — | `docker,mysql` profile |
| vets-service | 1 | — | `docker,mysql` profile |
| genai-service | 1 | — | `OPENAI_API_KEY` optional until the OpenAI secret is enabled |
| admin-server | 1 | — | |

## Prod settings

Namespace `petclinic-prod`. Manual sync in ArgoCD (CLAUDE.md).

| Service | Replicas (min) | HPA (min/max, CPU 70%) | Notes |
|---------|----------------|------------------------|-------|
| config-server | 2 | — | HA for config distribution |
| discovery-server | 2 | — | HA for registry |
| api-gateway | 2 | 2 / 6 | Public entry point |
| customers-service | 2 | 2 / 4 | |
| visits-service | 2 | 2 / 4 | |
| vets-service | 2 | 2 / 4 | |
| genai-service | 1 | 1 / 3 | |
| admin-server | 1 | — | Single replica is sufficient |

The HPA needs metrics-server (PETPLAT-72). Prod PodDisruptionBudgets and ResourceQuotas are in the spec but have no story yet, so they are not included.

## Placeholders to replace

These are intentionally left as `REPLACE_ME_*` so a manifest cannot deploy with a real-looking wrong value:

| Placeholder | Replace with | Where |
|-------------|--------------|-------|
| `REPLACE_ME_ECR_REGISTRY` | `{account}.dkr.ecr.eu-central-1.amazonaws.com` | overlay `images:` |
| `REPLACE_ME_IMAGE_TAG` | commit SHA (initial deploy: tag from PETPLAT-85) | overlay `images:` |
| `REPLACE_ME_RDS_ENDPOINT_PROD` | `terraform output -raw rds_endpoint` for prod | prod overlay ConfigMap patches |
| `REPLACE_ME_RDS_ENDPOINT` | base placeholder, always overridden by the overlay | base ConfigMaps (visits, customers, vets) |

The dev RDS endpoint is set in the dev overlay. Dev Terraform output `rds_endpoint` is its source.

## Apply

```bash
kubectl apply -f k8s/base/namespaces.yaml      # once per cluster
kubectl apply -k k8s/overlays/dev/apps          # dev services
kubectl apply -k k8s/overlays/prod/apps         # prod services (after manual review)
```

Render without applying:

```bash
kubectl kustomize k8s/overlays/dev/apps
```

Validate without changing the cluster:

```bash
kubectl kustomize k8s/overlays/dev/apps | kubectl apply --dry-run=client -f -
```
