# Deployment Guide

**Last Updated:** 2026-12-16

**Purpose:** Step-by-step process to deploy the Spring Petclinic platform to AWS (EKS, RDS, Secrets Manager) from this repository, for the dev environment first and then prod. Covers what runs, in what order, how to verify each step, how to roll back, and what is still manual.

## Table of Contents

- [Deployment Guide](#deployment-guide)
  - [Table of Contents](#table-of-contents)
  - [What gets deployed](#what-gets-deployed)
  - [Prerequisites](#prerequisites)
  - [Step 1: Infrastructure (Terraform)](#step-1-infrastructure-terraform)
  - [Step 2: Cluster access and namespaces](#step-2-cluster-access-and-namespaces)
  - [Step 3: Load balancer controller](#step-3-load-balancer-controller)
  - [Step 4: External Secrets Operator](#step-4-external-secrets-operator)
  - [Step 5: Container images](#step-5-container-images)
  - [Step 6: Application services](#step-6-application-services)
- [Manually applying al the 8 services](#manually-applying-al-the-8-services)
  - [step by step guide for manual implementation](#step-by-step-guide-for-manual-implementation)
  - [Step 7: Public entry point (Ingress)](#step-7-public-entry-point-ingress)
  - [Step 8: Verify](#step-8-verify)
  - [Remove pods](#remove-pods)
  - [Prod deployment](#prod-deployment)
  - [Rollback](#rollback)
  - [Stop and start the environment](#stop-and-start-the-environment)
  - [Known gaps](#known-gaps)

## What gets deployed

| Layer | Component | Source |
|-------|-----------|--------|
| AWS network | VPC, public subnets, security groups | `terraform/modules/vpc` |
| Kubernetes | EKS cluster, managed node group (t4g.small ARM), OIDC provider | `terraform/modules/eks` |
| Database | RDS MySQL 8.0 (db.t4g.micro, single-AZ), master credentials in Secrets Manager | `terraform/modules/rds` |
| Secrets | `petclinic/{env}/*` secrets, ESO IRSA role | `terraform/modules/secrets` |
| DNS | Route 53 zone, ACM certificate | `terraform/modules/dns` |
| Registry | ECR repositories `petclinic-{env}/<service>` | `terraform/modules/ecr` |
| Cluster add-ons | AWS Load Balancer Controller, External Secrets Operator | `scripts/install-lb-controller.sh`, `scripts/install-external-secrets.sh` |
| Application | 8 services in namespace `petclinic-{env}` | `k8s/base/`, `k8s/overlays/{env}/apps` |

Deployment order: infrastructure, then cluster add-ons, then images, then services, then Ingress. Within the services, Config Server starts first and Discovery second. The init containers enforce this.

## Prerequisites

Tools (versions tested on this repo):

| Tool | Used for |
|------|----------|
| Terraform 1.11 or newer | infrastructure (the modules need write-only arguments) |
| AWS CLI v2 | credentials, EKS kubeconfig, ECR login |
| kubectl | cluster operations (kustomize is built in) |
| Helm 3 | ESO chart rendering and LB controller install |
| Docker with buildx | building linux/arm64 images |
| Java 17 and Maven | building the application JARs |

AWS access: an IAM identity for the target account with rights to manage VPC, EKS, RDS, IAM, Secrets Manager, Route 53, ECR and ACM. Check the account before every step:

```bash
aws sts get-caller-identity
```

The application source is a separate repository, `spring-petclinic-microservices`. It is never modified by this repo.

## Step 1: Infrastructure (Terraform)

The state lives in S3 (`petclinic-terraform-state-<account-id>`). Create it once with `scripts/bootstrap-state.sh` if it does not exist.

```bash
cd terraform/environments/dev
terraform init -input=false -backend-config="bucket=petclinic-terraform-state-$(aws sts get-caller-identity --query Account --output text)"
```

Create `terraform/environments/dev/terraform.tfvars` (gitignored) from `terraform.tfvars.example`. It needs `eks_public_access_cidrs` (your IP as /32), `domain_name`, and optionally `alb_dns_name` and `alb_zone_id` once the ALB exists.

Set the OpenAI key only if you have one. It is optional and off by default:

```bash
read -rsp "OpenAI key (hidden, Enter to skip): " key; echo
if [ -n "$key" ]; then export TF_VAR_openai_api_key="$key"; fi
unset key
```

To enable the key, also set `create_openai_api_key = true` in `terraform.tfvars`. Details are in `docs/secrets-management.md`.

Plan, review, and apply the saved plan. Never apply without reviewing it:

```bash
terraform validate
terraform plan -out plan.out
terraform apply plan.out
unset TF_VAR_openai_api_key
```

Check the outputs you need later:

```bash
terraform output -raw eks_cluster_name
terraform output -raw rds_endpoint
terraform output -raw eso_role_arn
terraform output -raw lb_controller_role_arn
```

`plan.out`, `*.tfplan` and `destroy.out` are gitignored. Keep them out of commits.

## Step 2: Cluster access and namespaces

```bash
aws eks update-kubeconfig --name petclinic-dev --region eu-central-1
kubectl get --raw /readyz
kubectl apply -f k8s/base/namespaces.yaml
kubectl get ns petclinic-dev petclinic-prod
```

`namespaces.yaml` creates both namespaces with Pod Security labels (enforce `baseline`, warn `restricted`). Applying it again is safe.

## Step 3: Load balancer controller

Needed for the Ingress in Step 7.

```bash
helm search repo eks/aws-load-balancer-controller --versions | head -3
scripts/install-lb-controller.sh --env dev --chart-version <version-from-search>
```

The script reads its role ARN and VPC ID from Terraform and checks the AWS account before installing.

## Step 4: External Secrets Operator

Syncs `rds-credentials` (and, when enabled, `openai-api-key`) from Secrets Manager into the namespace.

```bash
scripts/install-external-secrets.sh --env dev --chart-version 2.15.0
```

The script downloads the chart, verifies its SHA-256 against the value recorded in the script, applies the CRDs and controller, applies `k8s/overlays/dev/external-secrets`, and waits for `rds-credentials` to be `Ready`.

Verify:

```bash
kubectl get clustersecretstore aws-secrets-manager
kubectl -n petclinic-dev get externalsecret rds-credentials
kubectl -n petclinic-dev get secret rds-credentials
```

## Step 5: Container images

The services are built from the application repo and pushed to ECR. Both a version tag and the commit SHA are pushed.

Log in to ECR:

```bash
scripts/ecr-login.sh --region eu-central-1
```

Build and push all eight services for linux/arm64:

```bash
scripts/build-push-images.sh --app-dir /path/to/spring-petclinic-microservices --env dev --version v1.0.0 --expected-account-id <account-id>
```

The script refuses to push if the tag already exists (prod tags are immutable). Choose a new `--version` for each release. Note the commit SHA it prints; the services use it as the image tag.

## Step 6: Application services

The overlays contain placeholders for the image registry and tag. Substitute them in a pipe, so account-specific values are not written into committed files:


```bash
 #You can export this variable before pass them
export REG="$(aws sts get-caller-identity --query Account --output text).dkr.ecr.eu-central-1.amazonaws.com" # gets the account id and substitute it
export TAG="<commit-sha-or-version>" # get the tag after the build-push script runs successfully (tags v1.0.0 and e8b747a.)

kubectl kustomize k8s/overlays/dev/apps \
  | sed -e "s|REPLACE_ME_ECR_REGISTRY|${REG}|g" -e "s|REPLACE_ME_IMAGE_TAG|${TAG}|g" \
  | kubectl apply -f -
```
# Manually applying al the 8 services

> Make sure all the followig are applied before going ahead:
- kubectl apply -f k8s/base/namespaces.yaml
- ECR registry is ready with 8 repos and the commit TAG or version
NB:  Images: they must already be in ECR under petclinic-dev/<service> with that tag. If not, the pods sit in ImagePullBackOff.

## step by step guide for manual implementation

**NB**: make sure the nodes desired and minimum capacity is increased to 4 before implementation

```bash
kubectl get nodes # 4 running nodes
kubectl apply -f k8s/base/namespaces.yaml
kubectl get namespaces | grep petclinic

kubectl apply -f k8s/base/config-server/ -n petclinic-dev

kubectl get pods -n petclinic-dev -w  

kubectl apply -f k8s/base/discovery-server/ -n petclinic-dev
kubectl apply -f k8s/base/customers-service/ -n petclinic-dev
kubectl apply -f k8s/base/visits-service/ -n petclinic-dev
kubectl apply -f k8s/base/vets-service/ -n petclinic-dev

kubectl apply -f k8s/base/admin-server/ -n petclinic-dev
kubectl apply -f k8s/base/api-gateway/ -n petclinic-dev
kubectl apply -f k8s/base/genai-service/ -n petclinic-dev

kubectl get pods -n petclinic-dev -w  


```

Watch the rollout in dependency order:

```bash
kubectl -n petclinic-dev rollout status deployment/config-server --timeout=10m
kubectl -n petclinic-dev rollout status deployment/discovery-server --timeout=10m
kubectl -n petclinic-dev get pods -w
```

Each service's init containers wait for Config Server and Discovery, and visits-service also waits for customers-service. The first start can take several minutes because the startup probe allows up to 5 minutes for Spring Boot.

The dev RDS endpoint is already set in `k8s/overlays/dev/apps/kustomization.yaml`. Check it against the output from Step 1 before the first deploy.

## Step 7: Public entry point (Ingress)

The Ingress is not part of the overlays yet. Its placeholders need real values, which come from Terraform:

```bash
ACM_ARN="$(terraform -chdir=terraform/environments/dev output -raw dns_certificate_arn)"
ALB_SG="$(terraform -chdir=terraform/environments/dev output -raw alb_sg_id)"
APP_HOST="$(terraform -chdir=terraform/environments/dev output -raw dns_app_fqdn)"

kubectl apply -f <(sed -e "s|REPLACE_ME_ACM_CERT_ARN|${ACM_ARN}|" \
  -e "s|REPLACE_ME_ALB_SG_ID|${ALB_SG}|" \
  -e "s|REPLACE_ME_APP_HOST|${APP_HOST}|" k8s/base/ingress/ingress.yaml)
```

`dns_app_fqdn` is null until `alb_dns_name` and `alb_zone_id` are set (after the ALB exists). Set them in `terraform.tfvars`, plan and apply, then run the Ingress step again.

## Step 8: Verify

```bash
kubectl -n petclinic-dev get deploy,svc,pods
kubectl -n petclinic-dev get hpa              # prod only; empty in dev
kubectl -n petclinic-dev get ingress petclinic-api-gateway

kubectl port-forward svc/config-server 8888 :8888 -n petclinic-dev &

curl http://localhost:8888/actuator/health

kubectl port-forward svc/discovery-server 8761 :8761 -n petclinic-dev &
curl http://localhost:8761/actuator/health

kubectl port-forward svc/api-gateway 8080:8080 -n petclinic-dev &

kubectl log -n petclinic-dev deployment/customer-service --tail=20

kubectl get ingress -n petclinic-dev
```
## Remove pods
kubectl delete -f k8s/base/customer-service/ -n petclinic-dev
kubectl delete -f k8s/base/cdiscvery-server/ -n petclinic-dev
kubectl delete -f k8s/base/config-server/ -n petclinic-dev


Health checks from inside the cluster (no public exposure):

```bash
kubectl -n petclinic-dev run smoke --rm -it --restart=Never --image=busybox:1.36 -- \
  sh -c 'wget -qO- http://api-gateway:8080/actuator/health; echo; wget -qO- http://customers-service:8081/actuator/health; echo'
```

Once the ALB has a DNS name and the Route 53 record exists, open `https://<dns_app_fqdn>` in a browser.

Check the secrets are wired without printing them:

```bash
kubectl -n petclinic-dev get secret rds-credentials -o jsonpath='{.data.username}' | base64 -d; echo
kubectl -n petclinic-dev exec deploy/customers-service -- sh -c 'test -n "$SPRING_DATASOURCE_PASSWORD" && echo "password set"'
```

## Prod deployment

Prod follows the same steps with `prod` in place of `dev`. Differences:

- Prod is not ready to deploy yet. `terraform/environments/prod` has no secrets or ESO module wired, and the prod namespace has no ESO install. Complete those before Step 2 onward.
- The prod overlay has placeholders that must be replaced before any sync: `REPLACE_ME_RDS_ENDPOINT_PROD` in the three database ConfigMap patches, and the registry and tag. Use `terraform output -raw rds_endpoint` from the prod environment.
- Replica counts and HPAs come from `k8s/overlays/prod/apps`. The HPAs need metrics-server, which is not installed by this repo yet (story PETPLAT-72).
- Use a new `--version` for every prod image. Prod ECR tags are immutable.
- Deploy manually and review the dry run first. The `prod` confirmation prompt exists only in `scripts/install-external-secrets.sh`, not in the application deploy.

```bash
REG="<account-id>.dkr.ecr.eu-central-1.amazonaws.com"
TAG="<new-version-or-sha>"
PROD_RDS="<prod-rds-endpoint-hostname>"

kubectl kustomize k8s/overlays/prod/apps \
  | sed -e "s|REPLACE_ME_ECR_REGISTRY|${REG}|g" -e "s|REPLACE_ME_IMAGE_TAG|${TAG}|g" -e "s|REPLACE_ME_RDS_ENDPOINT_PROD|${PROD_RDS}|g" \
  | kubectl apply --dry-run=server -f -
```

Only after the dry run is clean, run the same pipeline without `--dry-run=server`.

## Rollback

Services are versioned by image tag, so roll back by redeploying the previous tag:

```bash
kubectl -n petclinic-dev rollout history deployment/customers-service
kubectl -n petclinic-dev rollout undo deployment/customers-service
```

To roll back everything, render the overlay with the previous `TAG` and apply it with the same pipeline as Step 6. Rolling back the database is not automatic. Keep schema changes backward compatible.

## Stop and start the environment

To save cost when the environment is not in use:

```bash
scripts/stop-env.sh dev     # stops RDS and scales the node group to 0
scripts/start-env.sh dev    # resumes both and waits for them
scripts/env-status.sh dev   # shows the current state
```

The EKS control plane keeps running while stopped. Pods are not running while the node group is at 0, so the services are unavailable until you start the environment again.

## Known gaps

These are not done yet. Each one affects how the deployment is run or what it costs:

- **Deployment is manual.** `CLAUDE.md` describes ArgoCD GitOps, but `k8s/argocd/` does not exist. Services are applied with `kubectl`.
- **Images are built locally.** No CI workflow for the build and push exists in this repo. `scripts/build-push-images.sh` must be run by hand.
- **GenAI runs without a key until the OpenAI secret is enabled.** It then uses its built-in demo default.
- **Metrics-server is not installed** (PETPLAT-72). The prod HPAs show unknown targets until it is.
- **Ingress is outside the overlays** and needs its placeholders filled in (Step 7).
- **PodDisruptionBudgets and ResourceQuotas** from the spec are not created. They have no story yet.
- **RDS master password is in Terraform state.** Moving it to a write-only argument needs a planned migration (see `docs/secrets-management.md`).
- **Services share the RDS master credentials.** Per-service database users are not created.
- **The config-server image's `GIT_REPO` variable** is set in the ConfigMap from the story text. Confirm the image reads that name before the first deploy.
- **State bucket** uses SSE-S3 and has no TLS-only policy.
