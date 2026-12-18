# Problems Encountered and Solutions

A running log of the problems hit while building, rebuilding, and deploying the Petclinic platform (EKS, Terraform, Helm, ArgoCD-era add-ons) and the app repo CI pipeline. Each entry records the symptom, the cause, what was changed, and the status.

**Last updated:** 2026-12-18

**Repos covered**
- `petclinic-platform` (this repo): infrastructure, Helm, Kubernetes, and docs.
- `spring-petclinic-microservices` (app repo, `Tobilee10/spring-petclinic-microservices`): application code and GitHub Actions. CLAUDE.md marks it read-only for platform work. Changes there were made only with explicit approval and are noted below.

**Status key:** Resolved, Partially resolved, Open.

---

## 1. ALB DNS name and zone ID are needed on rebuild

**Symptom:** After destroy and recreate, `dns_app_fqdn` is null and the `petclinic-dev.{domain}` record is missing. `destroy-k8s.md` did not mention `alb_dns_name` or `alb_zone_id`.

**Cause:** The ALB is created by the AWS Load Balancer Controller from the Ingress, not by Terraform. Each rebuild creates a new ALB with a new DNS name. The `dns` module only creates the alias record when both `alb_dns_name` and `alb_zone_id` are set. `DEPLOYMENT-k8s.md` (line 74) also said to set them before the ALB exists, which contradicted line 238.

**Solution:** Recreate in this order:
1. `terraform apply` with both variables null.
2. Install the Load Balancer Controller and apply the Ingress. The host is empty on this first pass.
3. Read the ALB hostname from the Ingress status and its zone ID from `aws elbv2 describe-load-balancers`.
4. Set `alb_dns_name` and `alb_zone_id` in `terraform.tfvars`, then plan and apply.
5. Re-apply the Ingress so the host rule is filled in.

`destroy-k8s.md` now has these steps (Part 2, Steps 6–9). The stray `## get the alb_name...` fragment and the unclear line about ACM and ALB names were fixed.

**Status:** Resolved in docs. The procedure has not yet been run end to end on a full rebuild.

---

## 2. LB Controller install failed: chart version 2.15.0 not found

**Symptom:** `chart "aws-load-balancer-controller" matching 2.15.0 not found in eks index`.

**Cause:** `2.15.0` is the External Secrets chart version (`install-external-secrets.sh`). It was copied into the load balancer controller command.

**Solution:** Find the current chart version first: `helm search repo eks/aws-load-balancer-controller --versions | head -3`. The chart numbering is different from the app version, so 3.x is current. `destroy-k8s.md` now uses `--chart-version 3.8.0` with a note to use the newest version from the search.

**Status:** Resolved in docs.

**Open risk:** The controller IAM policy in `terraform/modules/eks/policies/aws-load-balancer-controller-iam-policy.json` has not been checked against controller 3.8.0. If the controller logs show `AccessDenied` on ELB or EC2 calls, compare the policy with the upstream one for that version.

---

## 3. `error: no objects passed to apply` when applying the Ingress

**Symptom:** The Ingress step printed `error: no objects passed to apply`.

**Cause:** The step pipes `sed` output into `kubectl apply -f -`. `sed` reads `k8s/base/ingress/ingress.yaml` relative to the current directory. If the command runs from the wrong directory, `sed` fails silently and `kubectl` receives empty input.

**Solution:** Run the Ingress step from the repo root, and check with `pwd` and `test -f k8s/base/ingress/ingress.yaml` first. The guide now says this.

**Status:** Resolved in docs.

---

## 4. Build pipeline: `Secret AWS_REGION is required, but not provided`

**Symptom:** `build-push.yml` line 86 failed: `Error when evaluating 'secrets'... Secret AWS_REGION is required, but not provided while calling`.

**Cause:** The reusable workflow `build-image.yml` declared `AWS_REGION` as a required secret. Nothing set it. The region is fixed at `eu-central-1` for the whole project, so it isn't secret.

**Solution:** In the app repo's `build-image.yml`:
- Removed the `AWS_REGION` input from `workflow_call` secrets.
- Hardcoded `aws-region: eu-central-1` in the OIDC step.

The first version of the edit pasted a duplicate step into the `secrets:` block, which made the YAML invalid. This was fixed by hand. The change is committed as `d2fb643` and pushed. The file was checked with a YAML parser.

Note: `AWS_REGION` was also created as a repo *variable*, not a secret. It is unused now and can be deleted.

**Status:** Resolved.

---

## 5. Trivy action: `Unable to resolve action aquasecurity/trivy-action@0.28.0`

**Symptom:** The Trivy step could not resolve `trivy-action@0.28.0`.

**Cause:** Trivy action release tags have a `v` prefix. `0.28.0` does not exist; `v0.28.0` does.

**Solution:** Changed to `@v0.36.0` (committed as `69291ea`, pushed).

---

## 6. Trivy action: `Unable to resolve action aquasecurity/setup-trivy@v0.2.1`

**Symptom:** The job failed during setup with `Unable to resolve action aquasecurity/setup-trivy@v0.2.1`.

**Cause:** `trivy-action@v0.28.0` calls `aquasecurity/setup-trivy@v0.2.1` internally. That tag does not exist. The error was in the action's own code, not in this repo's workflow files, which made it look unrelated.

**Solution:** Upgraded to `trivy-action@v0.36.0`. That version pins a valid `setup-trivy` release by commit SHA. The inputs used by the step still exist in v0.36.0. This fixed the setup error. The next run reached the image scan.

**Status:** Resolved.

---

## 7. Commit blocked by a hook in the app repo

**Symptom:** `git add` and `git commit` in the app repo failed with `PreToolUse:Bash hook error: [bash .claude/hooks/block-secret-commit.sh]: No stderr output`.

**Cause:** The hook is configured for the platform repo. The app repo has no `.claude/` directory, so the script path doesn't exist.

**Solution:** The hook was not bypassed. The change was committed by the user. The hook configuration should be made to work from either repo, or the app repo should have its own `.claude/` settings.

**Status:** Open (tooling). The commit was made manually.

---

## 8. OIDC: `Not authorized to perform sts:AssumeRoleWithWebIdentity`

**Symptom:** The `Configure AWS credentials (OIDC)` step failed in the build job. The `AWS_ROLE_ARN` secret was confirmed correct.

**Cause:** The app repo is a **fork** (`Tobilee10/spring-petclinic-microservices`) with GitHub's *immutable subject* setting enabled. The token's `sub` claim is now:

`repo:Tobilee10@173629115/spring-petclinic-microservices@1462253073:ref:refs/heads/main`

The role's trust policy matched the old format, `repo:Tobilee10/spring-petclinic-microservices:ref:refs/heads/main`, so the condition never matched. The AWS side was otherwise correct: the role exists, the OIDC provider exists, and the account is right.

**Solution:**
- Found the setting with `gh api repos/{owner}/{repo}/actions/oidc/customization/sub`.
- Added `github_owner_id` and `github_repo_id` variables to the platform's `github-oidc` module. The module builds the immutable subject when both are set, and falls back to the old format otherwise.
- Set the IDs in `terraform/environments/dev/main.tf` (173629115 and 1462253073).
- Ran `terraform plan`: one in-place change to the role's trust policy, nothing else. The user applied it. A later `plan` shows no drift.

**Status:** Resolved. The trust policy is applied in AWS. The platform changes to the module and `dev/main.tf` are not committed yet.

---

## 9. Trivy: CRITICAL CVEs fail the build on `vets-service`

**Symptom:** Trivy scan failed the build with 12 CRITICAL vulnerabilities.

**Cause:** The app used Spring Boot 4.0.1, which manages Tomcat 11.0.15 and other versions with known CVEs. The findings included `tomcat-embed-core` (6 CVEs), `spring-webmvc` 7.0.2, `spring-boot` 4.0.1, and `bcprov-jdk18on` 1.81.

**Solution:** In the app repo's root `pom.xml`, upgraded `spring-boot-starter-parent` from `4.0.1` to `4.0.6` (committed as `618c05c` and `97ddc84`, pushed). The upgrade fixed the Spring Boot and Tomcat findings.

**Mistake made along the way:** The first version also changed the *project* version from `4.0.1` to `4.0.6`. Every service module's parent still pointed at `4.0.1`, so Maven would have failed to resolve the parent for all modules. The project version was reverted to `4.0.1`. Check this when reviewing the pom.

`./mvnw -B -pl spring-petclinic-vets-service -am verify` passed.

**Status:** Partially resolved. The scan for `vets-service` has not been re-run since the upgrade.

---

## 10. Trivy: CRITICAL CVEs remain on `config-server` after the Boot upgrade

**Symptom:** The `config-server` build failed the Trivy scan with 13 CRITICAL CVEs:
- `tomcat-embed-core` 11.0.21 (fixed in 11.0.25)
- `spring-webmvc` 7.0.7 (fixed in 7.0.9)
- `spring-cloud-config-server` 5.0.0 (fixed in 5.0.3+)
- `bcprov-jdk18on` 1.81 (fixed in 1.84)

**Cause:**
- Spring Boot 4.0.6 manages Tomcat 11.0.21 and Spring Framework 7.0.7. Both are below the fixed versions.
- The Spring Cloud BOM (`spring-cloud.version` 2025.1.0) pulled in config-server 5.0.0.
- Spring Boot does not manage Bouncy Castle at all.

**Solution:** Added explicit overrides to the root `pom.xml`:
- `tomcat.version` 11.0.25
- `spring-framework.version` 7.0.9
- `spring-cloud.version` 2025.1.6 (newest 2025.1.x on Maven Central)
- `bouncycastle.version` 1.84, with a `bcprov-jdk18on` entry in `<dependencyManagement>`

`./mvnw -B -pl spring-petclinic-config-server -am verify` passed.

**Follow-up (run 50267047929):** The overrides were pushed as `3d02dcd`. The Trivy scan for `vets-service` then reported one remaining CRITICAL CVE: `CVE-2026-8763` in `bcprov-jdk18on` 1.84, fixed in 1.85. The other services were cancelled because the matrix stops on the first failure. The fix is `bouncycastle.version` 1.85 in the root `pom.xml`. The change is **not committed yet**. `./mvnw -B -pl spring-petclinic-vets-service -am verify` passes with 1.85.

**Status:** Partially resolved. The config-server scan has not been confirmed clean, because the 1.85 change is not pushed. I have not confirmed that Spring Cloud 2025.1.6 contains config-server 5.0.3 or later; the next scan will show it.

---

## 11. Remaining warnings in the build

**Symptom:** The run logs show `Node.js 20 is deprecated` for `actions/checkout@v4`, `actions/setup-java@v4`, `aws-actions/configure-aws-credentials@v4`, `docker/setup-buildx-action@v3`, `docker/setup-qemu-action@v3`, and `dorny/paths-filter@v3`. They also say `setup-java v4 is deprecated ... migrate to actions/setup-java@v5`.

**Cause:** The actions are pinned to old major versions.

**Status:** Open. These are warnings and don't block the build. Upgrade the actions when convenient, starting with `setup-java` to v5.

---

## 12. Service verification: config-server probes and visits-service startup

**Symptom:** A full check of all 8 services found two configuration problems. Maven verify for all modules and `scripts/validate-helm.sh` (16 of 16) passed.

**Causes and fixes:**
- **config-server probes** used `/actuator/health` for both readiness and liveness. The CLAUDE.md rule requires `/actuator/health/readiness` and `/actuator/health/liveness`. Fixed in `helm-values/config-server.yaml` (commit `0b095a4`).
- **visits-service startup** waited for `customers-service` as well as config-server and discovery-server. Services should depend only on infrastructure at startup, since Eureka handles runtime discovery. Removed the extra wait in `helm-values/visits-service.yaml` (commit `0b095a4`).
- **Netty CVE** on admin-server: pinned `netty.version` to 4.2.17.Final in the app repo's `pom.xml` (commit `3483667`).

**Open:**
- `config-server` `gitRepo` points to the upstream example repo `spring-petclinic/spring-petclinic-microservices-config`, not a repo the project owns. Best practice is a config repo owned by the project. This needs a decision and a repo before it changes.
- Every service has `image.tag: REPLACE_ME_IMAGE_TAG`. CI must replace it before ArgoCD syncs.
- `.claude/rules/helm.md` gives the dev registry as account `533267262133`. The AWS account in use is `960154456956`. The rules file and key names (`service.port`, `image.name`) don't match the chart.

**Status:** Resolved for the two configuration problems and the Netty CVE, committed but not pushed. The Trivy scan has not been re-run on the latest code.

## 13. CI pipeline passes end to end: Maven 429, ECR 403, dispatch 401

**Symptoms, in the order they appeared:**
- **Maven 429:** `visits-service` failed while the wrapper downloaded Maven 3.9.8 from `repo.maven.apache.org`. The eight parallel jobs all downloaded it at once. **Fix:** cache `~/.m2/wrapper` keyed on `maven-wrapper.properties` in `build-image.yml` (app repo commit `f70f88c`).
- **ECR 403:** The image layers uploaded, then the manifest `HEAD` request failed with `403 Forbidden`. The GitHub role's ECR policy lacked `ecr:BatchGetImage`. **Fix:** added it to the push policy in `terraform/modules/github-oidc/main.tf` and applied the saved plan. Only that policy changed. CloudTrail showed no denied events, so the cause was confirmed by the successful push after the change, not by a log entry.
- **Dispatch 401:** The notify job sent `secrets.PLATFORM_REPO_TOKEN`, which is not set in the app repo. The token sent was empty. **Fix:** use `PLATFORM_SECRET_TOKEN`, which is set (app repo commit `72e1f79`).

**Test that proved it:** The run on `72e1f79` skipped the build, because the commit changed only a workflow file. A later push that changed `spring-petclinic-vets-service/` (`3f45931`) ran every job, and all three succeeded: build, image push, and notify.

**Status:** Resolved. The Terraform change is applied but not committed in the platform repo.

## 14. Dev environment brought up with Argo CD (post-deploy issues)

**Result:** All eight dev Applications are Healthy (last checked after PR #4). Argo CD is installed, RBAC is applied, and the Applications sync from `main`.

**Issues, in the order they were hit:**

- **Argo CD dev deployed placeholder images.** `helm-values/dev.yaml` had `registry: REPLACE_ME_ECR_REGISTRY`, and seven services still had `REPLACE_ME_IMAGE_TAG`. The chart only rejected empty values, so the placeholders rendered and the pods failed with `InvalidImageName`. **Fix (PR #2):** the chart fails at render time on `REPLACE_ME` values. The registry is now set by `update-image-tags.yml` from the `ECR_REGISTRY` repository variable, not typed into the repo. The workflow also gained a `workflow_dispatch` trigger, and the seven tags were set to `9aa0790`.
- **Argo CD Applications deleted.** Someone deleted the Applications (`admin deleted application`). Deleting an Application with its cascade finalizer removes the workloads it created. They were re-applied with `kubectl apply -f k8s/argocd/applications/dev/`.
- **Config-server crash loop: probe endpoints missing.** `/actuator/health/readiness` and `/liveness` returned 404 or 500, so the kubelet restarted the pod. Every service waits on config-server in its init container, so none started. **Fix (PR #3):** set `MANAGEMENT_ENDPOINT_HEALTH_PROBES_ENABLED`, `MANAGEMENT_HEALTH_LIVENESSSTATE_ENABLED` and `MANAGEMENT_HEALTH_READINESSSTATE_ENABLED` on all services. This did **not** fix config-server.
- **Root cause of the config-server loop:** `spring-petclinic-config-server` had no `spring-boot-starter-actuator` dependency, so Actuator was not on the classpath. `/actuator/health/readiness` fell through to the config controller, which tried to read a Git label called `readiness` and logged `Cannot check out from unborn branch`. That message was a side effect, not the cause. **Fix (app repo `b4ea4bb`):** added the Actuator starter. Verified locally: readiness and liveness return 200. The pipeline built and scanned the image and dispatched the tag. Config-server became Healthy.
- **Node `ip-10-0-2-249` NotReady.** The kubelet stopped reporting. The node's memory limits were overcommitted (173%): eight services with 512Mi limits on two `t4g.small` nodes (2 GB each). The node was replaced; the replacement is `ip-10-0-2-151`.
- **Customers and visits: unresolved database hostname.** `UnresolvedAddressException` appeared while the new node was settling. DNS resolved the RDS endpoint when tested, and the pods started after a restart.
- **Visits: `Too many connections`.** The RDS instance is `db.t4g.micro`, with `max_connections` = `{DBInstanceClassMemory/12582880}` (about 85). Each pod's Hikari pool defaults to 10, and a rolling update runs old and new pods together. **Fix (PR #4):** `database.hikariMaxPoolSize` sets `SPRING_DATASOURCE_HIKARI_MAXIMUM_POOL_SIZE` for database services only. Dev is set to 5; prod keeps the default of 10.

**Open items:**
- Node sizing: two `t4g.small` nodes cannot hold the eight services at their 512Mi limits. Options are a larger node group, lower per-env memory limits, or both.
- Prod: its values have not been reviewed for the registry, tags, or pool size. Prod is still manual sync.
- Pool sizing for prod should be checked against the prod RDS instance class.
- Temporary worktrees under `/tmp` should be removed after the PRs are merged.

## Current state

| Area | State |
|------|-------|
| `petclinic-platform` docs | Updated: `destroy-k8s.md`, `DEPLOYMENT-k8s.md` (uncommitted) |
| `petclinic-platform` Terraform | `github-oidc` module and `dev/main.tf` changed (uncommitted); trust policy applied in AWS |
| App repo `build-image.yml` | Pushed: region hardcoded (`d2fb643`), Trivy v0.36.0 (`69291ea`) |
| App repo `pom.xml` | Pushed: Spring Boot 4.0.6 (`618c05c`, `97ddc84`) and config-server overrides (`3d02dcd`). Bouncy Castle 1.85 bump **uncommitted** |
| `vets-service` scan | Failed on one CRITICAL (`CVE-2026-8763`, bcprov 1.84). The 1.85 fix is uncommitted |
| `config-server` scan | Not confirmed clean (run cancelled after `vets-service` failed) |
| Other services | Not yet verified. They have the same root parent, so the upgrade applies to them, but their scans have not run |

## Next steps

1. Commit and push the Bouncy Castle 1.85 change (verified with `verify`).
2. Check the next Trivy run for `vets-service` and `config-server`, including the Spring Cloud version.
3. Re-run the scan for each remaining service.
4. Commit the platform repo's `github-oidc` module and `dev/main.tf` changes.
5. Plan and run the full destroy and recreate from `destroy-k8s.md`, which has not been done end to end yet.
6. Deal with the Node 20 and `setup-java` warnings.
