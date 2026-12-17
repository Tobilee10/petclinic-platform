# Rollback Runbook

**Last Updated:** 2026-12-16

**Purpose:** Roll back a Petclinic service in `petclinic-dev` or `petclinic-prod` to a known-good image tag, using GitOps (preferred), Helm, or an emergency `kubectl` undo.

## Table of Contents

- [How deployments work](#how-deployments-work-read-first)
- [Option A: GitOps rollback](#option-a-gitops-rollback-preferred-source-of-truth)
- [Option B: Helm rollback](#option-b-helm-rollback-current-dev-state-no-argocd)
- [Option C: Emergency kubectl undo](#option-c-emergency-kubectl-rollout-undo-last-resort)
- [Verifying a rollback](#verifying-a-rollback)
- [Prod-specific checks](#prod-specific-checks)
- [Decision table](#decision-table)
- [After any rollback](#after-any-rollback)

## How deployments work (read first)

- CI builds and pushes images to ECR, tagged with the 7-character commit SHA (`petclinic-{env}/<service>:<sha>`).
- The `update-image-tags` workflow (`.github/workflows/update-image-tags.yml`) rewrites `image.tag` in `helm-values/<service>.yaml` for all 8 services and commits to `main`.
- The deploy is a Git change. ArgoCD (dev: auto-sync, prod: manual sync) applies the change.
- **ArgoCD is not installed yet** (`k8s/argocd/` does not exist). Until it is, deployments are manual `helm upgrade --install` runs, so the rollback steps below use Helm for dev. Once ArgoCD is in place, use the Git-based rollback (Option A) for everything.

Images are tagged with immutable SHAs, so any previous tag can be redeployed as long as it is still in ECR. Do not rely on `latest`.

## Option A: GitOps rollback (preferred, source of truth)

Use this whenever the platform repo is the source of truth (ArgoCD in place, or you want the rollback recorded in Git).

1. Find the commit that introduced the bad tag:
   ```bash
   git log --oneline -- helm-values/<service>.yaml
   ```
2. Revert only that service's tag, or set the previous SHA explicitly:
   ```bash
   # Option A1: set the previous tag explicitly (preferred - also safe if other services changed in the same commit)
   GOOD_SHA=<known-good-7-char-sha>
   yq -i ".image.tag = \"${GOOD_SHA}\"" helm-values/<service>.yaml
   git add helm-values/<service>.yaml
   git commit -m "revert(<service>): roll back image tag to ${GOOD_SHA}"
   git push origin main

   # Option A2: revert the whole commit (affects all 8 services if that commit touched all of them)
   git revert <commit-sha>
   git push origin main
   ```
3. Confirm the image exists in ECR before pushing:
   ```bash
   aws ecr describe-images --region eu-central-1 \
     --repository-name petclinic-dev/<service> --image-ids imageTag=${GOOD_SHA}
   ```
4. Sync:
   - Dev: ArgoCD auto-syncs. Wait for `Synced / Healthy`.
   - Prod: `argocd app sync <service>-prod` (manual approval required).

## Option B: Helm rollback (current dev state, no ArgoCD)

Use for dev while deployments are still manual Helm releases. Helm rollback reverts the cluster only. **Git still holds the bad tag**, so fix Git afterwards (Option A) or the next `helm upgrade` will redeploy it.

```bash
# List revisions
helm history <service> -n petclinic-dev

# Roll back to the previous revision
helm rollback <service> -n petclinic-dev

# Or a specific revision
helm rollback <service> <revision> -n petclinic-dev

# Verify
kubectl rollout status deploy/<service> -n petclinic-dev
kubectl get pods -n petclinic-dev -l app.kubernetes.io/name=<service>
```

Then update `helm-values/<service>.yaml` to the rolled-back tag (Option A, step 2) so Git matches the cluster.

## Option C: Emergency `kubectl rollout undo` (last resort)

Only when Helm/Git rollback is not fast enough and the service is down. It reverts the Deployment's pod template to the previous ReplicaSet. It does **not** update Helm or Git, so reconcile both straight afterwards.

```bash
kubectl rollout undo deploy/<service> -n petclinic-dev
kubectl rollout status deploy/<service> -n petclinic-dev
```

Prod note: `kubectl` changes to prod are not a substitute for an ArgoCD sync. If ArgoCD has self-heal on prod, it will revert the manual change, so use Option A.

## Verifying a rollback

```bash
# Image tag running in the cluster
kubectl get deploy <service> -n petclinic-dev \
  -o jsonpath='{.spec.template.spec.containers[0].image}{"\n"}'

# Pods healthy
kubectl get pods -n petclinic-dev -l app.kubernetes.io/name=<service>

# Health endpoint (port-forward)
kubectl port-forward -n petclinic-dev deploy/<service> 8080:<port>
curl -fsS localhost:8080/actuator/health/readiness
```

Check that the running tag matches the value in `helm-values/<service>.yaml`.

## Prod-specific checks

- Prod deployments use manual ArgoCD sync. Do not run `argocd app sync` until the rollback commit is reviewed.
- Prod has HPAs and PDBs. A rollout with `maxUnavailable` respects the PDB; if `rollout status` hangs, check `kubectl get pdb -n petclinic-prod`.
- Database migrations are not automatically reversed. If the bad release changed the schema, rolling back the image alone may not be safe. Check with the owning team first.

## Decision table

| Situation | Action |
|-----------|--------|
| Bad release, ArgoCD available | Option A (git revert or set previous SHA), sync |
| Bad release, dev, no ArgoCD | Option B (`helm rollback`), then Option A to fix Git |
| Service down, need it back in minutes | Option C, then reconcile Git and Helm |
| Image tag missing in ECR | Do not roll back to it; build and push a fixed image, or pick an older SHA that exists |

## After any rollback

1. Record the incident: time, service, bad SHA, good SHA, cause.
2. Confirm `helm-values/` on `main` matches the running cluster.
3. Open a fix PR in `spring-petclinic-microservices` for the root cause. Do not edit the app repo from this repo.
