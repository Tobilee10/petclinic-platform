# Helm Chart Guide: petclinic-service

**Last Updated:** 2026-12-16

**Purpose:** How the generic Helm chart in `helm/petclinic-service/` deploys all eight Petclinic services, how values are layered, how to deploy, add, or change a service, and how to validate. Backlog: PETPLAT-107 to PETPLAT-111. Spec: [Helm Charts](technical-spec.md#helm-charts).

## Table of Contents

- [Helm Chart Guide: petclinic-service](#helm-chart-guide-petclinic-service)
  - [Table of Contents](#table-of-contents)
  - [Chart structure](#chart-structure)
  - [Values hierarchy](#values-hierarchy)
  - [Deploy a service](#deploy-a-service)
  - [Change replicas, resources, or environment variables](#change-replicas-resources-or-environment-variables)
  - [Add a new service](#add-a-new-service)
  - [Validate](#validate)
  - [Relation to the Kustomize manifests](#relation-to-the-kustomize-manifests)
  - [ArgoCD (E-17)](#argocd-e-17)

## Chart structure

```
helm/petclinic-service/
├── Chart.yaml                 # name petclinic-service, version 0.1.0
├── values.yaml                # defaults common to all services
└── templates/
    ├── _helpers.tpl           # labels, selector labels, namespace, image reference
    ├── serviceaccount.yaml    # ServiceAccount, automountServiceAccountToken false
    ├── configmap.yaml         # CONFIG_SERVER_URL, DISCOVERY_SERVER_URL, GIT_REPO, SPRING_DATASOURCE_URL
    ├── deployment.yaml        # probes, resources, security context, init containers, env, secret refs
    ├── service.yaml           # ClusterIP, named port "http"
    ├── hpa.yaml               # rendered only when autoscaling is enabled for the service and environment
    └── pdb.yaml               # rendered only when podDisruptionBudget is enabled for the service and environment
```

Every object is named after `name` in the values (for example `customers-service`). The Helm release name is not used in object names, so the release name can be anything.

Every object is created in `petclinic-{environment}`, where `environment` is `dev` or `prod`. The render fails if `environment` or `image.*` is missing.

## Values hierarchy

Helm applies the files left to right; later files win:

```
helm/petclinic-service/values.yaml   <  helm-values/{service}.yaml  <  helm-values/{env}.yaml  <  --set flags
   defaults                             per-service settings             per-environment settings   one-off overrides
```

| File | Holds | Who edits it |
|------|-------|--------------|
| `values.yaml` | Defaults: probe timing, resources, security context, init image, HPA and PDB off | Chart maintainers |
| `helm-values/{service}.yaml` | Name, component, port, Spring profiles, init dependencies, probe paths, DB and OpenAI flags, image tag | Service owners. CI updates `image.tag`. |
| `helm-values/dev.yaml` / `prod.yaml` | Environment name, image registry and repository prefix, datasource URL, and for prod the per-service `serviceOverrides` (replicas, HPA, PDB) | Platform team |

Prod per-service settings live in `prod.yaml` under `serviceOverrides.<service-name>`. Dev has none, so it uses the defaults: one replica, no HPA, no PDB. A partial override merges over the defaults: an override that sets only `minReplicas` keeps the default for every other HPA field.

## Deploy a service

Replace the image tag with the commit SHA that the build pushed:

```bash
export SHA=<commit-sha>

helm upgrade --install config-server helm/petclinic-service/ -n petclinic-dev \
  -f helm-values/config-server.yaml \
  -f helm-values/dev.yaml \
  --set image.tag=${SHA}

helm upgrade --install discovery-server helm/petclinic-service/ -n petclinic-dev \
  -f helm-values/discovery-server.yaml \
  -f helm-values/dev.yaml \
  --set image.tag=${SHA}

helm upgrade --install vets-service helm/petclinic-service/ -n petclinic-dev \
  -f helm-values/vets-service.yaml \
  -f helm-values/dev.yaml \
  --set image.tag=${SHA}

helm upgrade --install visits-service helm/petclinic-service/ -n petclinic-dev \
  -f helm-values/visits-service .yaml \
  -f helm-values/dev.yaml \
  --set image.tag=${SHA}

helm upgrade --install customers-service helm/petclinic-service/ \
  -f helm-values/customers-service.yaml \
  -f helm-values/dev.yaml \
  --set image.tag=${SHA}

helm upgrade --install api-gateway helm/petclinic-service/ -n petclinic-dev \
  -f helm-values/api-gateway.yaml \
  -f helm-values/dev.yaml \
  --set image.tag=${SHA}

helm upgrade --install admin-server helm/petclinic-service/ -n petclinic-dev \
  -f helm-values/admin-server.yaml \
  -f helm-values/dev.yaml \
  --set image.tag=${SHA}

helm upgrade --install genai-service helm/petclinic-service/ -n petclinic-dev \
  -f helm-values/genai-service.yaml \
  -f helm-values/dev.yaml \
  --set image.tag=${SHA}


helm history config-server -n petclinic-dev
kubetcl get pods -n petclinic-dev
helm list -n petclinic-dev

helm template customers-service helm/petclinic-service/ -n petclinic-dev \
  -f helm-values/customers-service.yaml -f helm-values/dev.yaml --set image.tag=${SHA}
```



Prod uses the same command with `-f helm-values/prod.yaml`. Helm does not manage the namespace; the chart derives it from `environment`.

Preview before deploying:

```bash
helm template customers-service helm/petclinic-service/ -n petclinic-dev \
  -f helm-values/customers-service.yaml -f helm-values/prod.yaml --set image.tag=${SHA}
```

Check the release:

```bash
helm list -n petclinic-dev
kubectl -n petclinic-dev rollout status deployment/customers-service
```

Deploy in dependency order: `config-server`, then `discovery-server`, then the rest. The init containers enforce this at runtime, but the order makes the first start faster.

## Change replicas, resources, or environment variables

| Change | Where | Example |
|--------|-------|---------|
| Replicas in dev | Not supported per service. Dev is always 1 unless `replicaCount` is changed in `dev.yaml` (applies to all services). | `replicaCount: 2` in `dev.yaml` |
| Replicas in prod | `prod.yaml`, `serviceOverrides.<service>.replicaCount` | `replicaCount: 3` |
| HPA in prod | `prod.yaml`, `serviceOverrides.<service>.autoscaling` | `enabled: true`, `minReplicas`, `maxReplicas`, `targetCPUUtilizationPercentage` |
| PDB in prod | `prod.yaml`, `serviceOverrides.<service>.podDisruptionBudget` | `enabled: true`, `minAvailable: 1` |
| Resources | The service file, under `resources` | `requests`/`limits` for cpu and memory |
| Spring profiles | The service file, `springProfiles` | `"docker,mysql"` |
| Extra environment variables | Not in the chart yet. Add a block to `templates/deployment.yaml` under `env`, or open a story. | — |
| Database URL | `dev.yaml` or `prod.yaml`, `database.datasourceUrl` | `jdbc:mysql://<endpoint>:3306/petclinic` |

Prod HPA targets and PDB settings match the Kustomize overlays and the spec tables. HPAs need metrics-server (PETPLAT-72).

## Add a new service

1. Create `helm-values/<name>.yaml` by copying a similar service. Set `name`, `component`, `port`, `springProfiles`, `discoveryServerUrl`, `initDependencies`, `probes`, and `image.tag` (`REPLACE_ME_IMAGE_TAG` until the first build).
2. Add the service to `prod.yaml` under `serviceOverrides` with `replicaCount`, `autoscaling`, and `podDisruptionBudget`. Dev needs no entry.
3. Add the service name to `ALL_SERVICES` in `scripts/validate-helm.sh`.
4. Validate: `scripts/validate-helm.sh <name>`.
5. Add the ArgoCD Application once E-17 is in place (see below).

## Validate

Run for all services in both environments:

```bash
scripts/validate-helm.sh
```

For each service and environment the script runs `helm lint --strict`, `helm template`, `kubectl apply --dry-run=client` on the rendered output, and checks that:

- the Deployment, Service, ConfigMap, and ServiceAccount are named after the service and sit in `petclinic-{env}`,
- dev renders no HPA and no PDB,
- prod HPAs and PDBs match `prod.yaml`,
- every container and init container runs non-root with `allowPrivilegeEscalation: false`, drops ALL capabilities, and uses `imagePullPolicy: Always`.

The dry run needs a reachable cluster for API discovery but changes nothing.

Lint one chart manually with values:

```bash
helm lint helm/petclinic-service/ -f helm-values/customers-service.yaml -f helm-values/dev.yaml --strict
```

A bare `helm lint helm/petclinic-service/` (without values) fails on purpose: `environment` and `image.*` are required, so a chart cannot render without a target.

## Relation to the Kustomize manifests

The Kustomize manifests in `k8s/base/` and `k8s/overlays/` were the source of truth for this chart. The rendered dev output matches them exactly, except for the `managed-by` label, which is `Helm` here and `kustomize` there.

Prod differs in three intentional ways:

- The chart renders the six PodDisruptionBudgets from the spec. The Kustomize overlays do not have them yet.
- HPA-managed Deployments omit `spec.replicas`, so the HPA owns the count.
- The HPA component label is the service's component (`gateway` or `service`), not `scaling`.

The Ingress and namespaces are not in the chart. They stay in `k8s/base/`. The External Secrets resources also stay in `k8s/overlays/{env}/external-secrets`, as the spec says.

## ArgoCD (E-17)

ArgoCD is not installed yet (`k8s/argocd/` does not exist). Once it is, one Application per service and environment (16 in total) points at this chart with the same two value files, for example:

```yaml
source:
  repoURL: <repo-url>
  path: helm/petclinic-service
  helm:
    valueFiles:
      - ../../helm-values/customers-service.yaml
      - ../../helm-values/dev.yaml
```

Dev uses automated sync with prune and self-heal. Prod uses manual sync (CLAUDE.md). CI updates `image.tag` in `helm-values/{service}.yaml` and commits; ArgoCD picks up the change. Until then, deploy with the `helm upgrade --install` command above.
