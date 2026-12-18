# Destroy and Recreate the Dev Environment

**Last Updated:** 2026-12-18

**Purpose:** Tear down the `dev` environment (EKS, RDS, ECR, Secrets Manager, VPC, Route 53, OIDC) and rebuild it from this repo. Covers what Terraform does and does not remove, the data you will lose, and the order to recreate.

## Table of Contents

- [Before you start](#before-you-start)
- [What is destroyed and what survives](#what-is-destroyed-and-what-survives)
- [Part 1: Destroy](#part-1-destroy)
- [Part 2: Recreate](#part-2-recreate)
- [Known gotchas](#known-gotchas)

## Before you start

**Approval.** `terraform destroy` needs explicit approval (CLAUDE.md). The steps below only run after you have reviewed the destroy plan yourself.

**Confirm the account.** Destroying in the wrong account is the main risk here:

```bash
aws sts get-caller-identity --query Account --output text   # must be 960154456956
export AWS_DEFAULT_REGION=eu-central-1
```

**Back up the database.** Dev RDS is set with `skip_final_snapshot = true` and `deletion_protection = false`, so destroying it deletes the data with no snapshot. Take a manual snapshot first if you want to keep anything:

```bash
aws rds create-db-snapshot \
  --db-instance-identifier petclinic-dev-mysql \
  --db-snapshot-identifier petclinic-dev-pre-destroy-$(date +%Y%m%d%H%M)
aws rds wait db-snapshot-available \
  --db-snapshot-identifier petclinic-dev-pre-destroy-<timestamp>
```

Snapshots are not managed by Terraform, so they survive the destroy. Delete them yourself when you no longer need them.

**Save what you will need to recreate.** The recreate steps read these from files in the repo, but note them anyway:
- Your current public IP, for `eks_public_access_cidrs` (the EKS API endpoint only accepts that CIDR).
- Your domain name (`domain_name`). The ACM certificate is created by Terraform. The ALB DNS name and zone ID are not saved: the ALB is new after every rebuild, so you read them again in Part 2, Step 7.

## What is destroyed and what survives

| Resource | Managed by | After destroy |
|----------|-----------|---------------|
| EKS cluster and node group | `terraform/modules/eks` (dev state) | Deleted |
| RDS MySQL `petclinic-dev-mysql` | `terraform/modules/rds` | Deleted, no final snapshot, data lost |
| Secrets Manager secrets (`rds-credentials`, OpenAI, git) | `terraform/modules/secrets` | Deleted immediately (recovery window 0) |
| ECR repositories `petclinic-dev/*` | `terraform/modules/ecr` | Deleted, including all images (dev uses force delete) |
| VPC, subnets, security groups | `terraform/modules/vpc` | Deleted |
| Route 53 hosted zone | Looked up as a data source in `terraform/modules/dns` | **Kept** (not in the destroy plan) |
| ACM wildcard certificate, app and validation DNS records | `terraform/modules/dns` | Deleted, recreated on apply |
| GitHub OIDC provider and `petclinic-github-actions-role` | `terraform/modules/github-oidc` | Deleted; recreated by apply |
| ALB created by the Ingress | Load Balancer Controller (not in Terraform state) | **Not deleted by Terraform**; remove it first (Part 1, Step 1) |
| Helm releases and ESO/LBC installs | Helm/kubectl (not in Terraform state) | Removed with the cluster, but remove them first to avoid orphaned ALBs |
| Terraform state bucket and lock table | `scripts/bootstrap-state.sh` | **Kept** (not part of the dev state) |
| Application repo and platform repo | Git | Unchanged |
| Manual RDS snapshots | You | Kept until you delete them |

## Part 1: Destroy

### Step 1: Remove Kubernetes-created AWS resources

Terraform cannot delete the ALB, because the Load Balancer Controller created it. If it still exists when the VPC is destroyed, the destroy fails on the subnets or security groups.

Delete the Ingress first, then wait for the ALB to disappear:

```bash
aws eks update-kubeconfig --name petclinic-dev --region eu-central-1
kubectl get ingress -A
kubectl delete ingress --all -n petclinic-dev
kubectl get ingress -A   # wait until empty
aws elbv2 describe-load-balancers --region eu-central-1 \
  --query 'LoadBalancers[].{name:LoadBalancerName,vpc:VpcId}' --output table
```

Wait until no load balancer is listed for the `petclinic-dev` VPC. Remaining ENIs can block subnet deletion, so check them too:

```bash
aws ec2 describe-network-interfaces --region eu-central-1 \
  --filters Name=description,Values='ELB *' \
  --query 'NetworkInterfaces[].{id:NetworkInterfaceId,vpc:VpcId}' --output table
```

### Step 2: Uninstall the Helm releases

Removes the workloads cleanly before the cluster goes away:

```bash
for svc in admin-server api-gateway config-server customers-service \
           discovery-server genai-service vets-service visits-service; do
  helm uninstall "$svc" -n petclinic-dev || true
done
kubectl delete -k k8s/overlays/dev/external-secrets/ --ignore-not-found
helm uninstall external-secrets -n external-secrets || true
helm uninstall aws-load-balancer-controller -n kube-system || true
```

Verify nothing is left in the application namespaces:

```bash
helm list -A
kubectl get all -n petclinic-dev
```

### Step 3: Plan the destroy and review it

```bash
cd terraform/environments/dev
terraform init -input=false -backend-config="bucket=petclinic-terraform-state-$(aws sts get-caller-identity --query Account --output text)"
terraform plan -destroy -out destroy.tfplan
terraform show destroy.tfplan | grep -E "will be destroyed|Plan:" | sed 's/^ *//' | sort | uniq -c | head -80
```

Check that the plan destroys only what you expect: the list in [What is destroyed](#what-is-destroyed-and-what-survives). Stop if it includes resources you did not expect, or anything in the state bucket.

### Step 4: Apply the destroy plan

Only after approval:

```bash
terraform apply destroy.tfplan
```

Terraform takes the saved plan, so it does not ask again. `destroy.tfplan` is gitignored; delete it afterwards:

```bash
rm -f destroy.tfplan destroy.out
```

Expect 15 to 25 minutes. EKS and RDS take the longest.

### Step 5: Verify the destroy

```bash
aws eks list-clusters --region eu-central-1
aws rds describe-db-instances --region eu-central-1 --query 'DBInstances[].DBInstanceIdentifier'
aws ecr describe-repositories --region eu-central-1 --query 'repositories[].repositoryName' --output table
aws ec2 describe-vpcs --region eu-central-1 --filters Name=tag:Project,Values=petclinic --query 'Vpcs[].VpcId'
aws iam get-open-id-connect-provider --open-id-connect-arn arn:aws:iam::960154456956:oidc-provider/token.actions.githubusercontent.com 2>&1 | head -1
aws secretsmanager list-secrets --region eu-central-1 --query 'SecretList[?starts_with(Name, `petclinic`)].Name'
```

Each should return nothing for `petclinic-dev`. The state bucket and lock table should still exist. Check the state bucket:

```bash
aws s3 ls s3://petclinic-terraform-state-960154456956/petclinic/
```

## Part 2: Recreate

Run these from the repo root unless a step says otherwise.

### Step 1: Set the EKS access CIDR and node sizes in Terraform, not the console

Set these in `terraform/environments/dev/terraform.tfvars` (gitignored):

- `eks_public_access_cidrs`: your current public IP as `/32`. Check it with `curl -s https://checkip.amazonaws.com`. If the IP is wrong, `kubectl` times out.
- Node group size: set the desired, minimum and maximum counts you want in the EKS module inputs. If you change nodes in the console, the next `terraform apply` reverts the change, which is what happened earlier.

Recreate only the state bucket if it is missing (normally it is still there):

```bash
scripts/bootstrap-state.sh   # only if the bucket does not exist
```

### Step 2: Terraform apply

```bash
cd terraform/environments/dev
terraform init -input=false -backend-config="bucket=petclinic-terraform-state-$(aws sts get-caller-identity --query Account --output text)"
terraform validate
terraform plan -out plan.out
terraform apply plan.out
```

Review the plan before applying. It should only create resources, with no changes to existing ones.

Set the OpenAI key only if you have one; it is optional and off by default. See `docs/secrets-management.md`.

Wait for the nodes to be `Ready` before continuing:

```bash
aws eks update-kubeconfig --name petclinic-dev --region eu-central-1
kubectl get nodes -w
```

### Step 3: Namespaces and cluster add-ons

```bash
kubectl apply -f k8s/base/namespaces.yaml
# Pick the chart version first. Chart numbers are not the app version (2.x is old).
helm repo add eks https://aws.github.io/eks-charts && helm repo update eks
helm search repo eks/aws-load-balancer-controller --versions | head -3
scripts/install-lb-controller.sh --env dev --chart-version 3.8.0   # use the newest CHART VERSION from the search
scripts/install-external-secrets.sh --env dev --chart-version 2.15.0
```

Verify the add-ons:

```bash
kubectl get pods -n kube-system -l app.kubernetes.io/name=aws-load-balancer-controller
kubectl get clustersecretstore aws-secrets-manager
kubectl -n petclinic-dev get externalsecret rds-credentials
```

`rds-credentials` should show `SecretSynced` / `Ready=True`.

### Step 4: Build and push the images

The ECR repositories are new and empty. The `helm-values/` files still point at tags that no longer exist in ECR. Push the images before deploying, otherwise the pods fail with `ImagePullBackOff`.

Either push a change under a service folder in the app repo so `build-push` runs, or build locally:

```bash
scripts/ecr-login.sh --region eu-central-1
scripts/build-push-images.sh --app-dir /path/to/spring-petclinic-microservices --env dev --version v1.0.0 --expected-account-id 960154456956
```

Confirm the tag exists for every service:

```bash
for svc in admin-server api-gateway config-server customers-service discovery-server genai-service vets-service visits-service; do
  aws ecr describe-images --region eu-central-1 --repository-name petclinic-dev/$svc \
    --query 'imageDetails[].imageTags' --output text
done
```

### Step 5: Deploy the services with Helm

The release name is the service name. Use the tag that Step 4 pushed. Run the commands in dependency order: `config-server`, then `discovery-server`, then the rest.

```bash
export REG="960154456956.dkr.ecr.eu-central-1.amazonaws.com"
export TAG="<sha-or-version-from-step-4>"

for svc in config-server discovery-server api-gateway customers-service \
           visits-service vets-service genai-service admin-server; do
  helm upgrade --install "$svc" helm/petclinic-service \
    -n petclinic-dev \
    -f "helm-values/${svc}.yaml" -f helm-values/dev.yaml \
    --set image.registry="$REG" --set image.tag="$TAG" \
    --wait --timeout 6m
done
```

Verify:

```bash
helm list -n petclinic-dev
kubectl get pods -n petclinic-dev
```

All eight pods should be `Running` and `1/1`.

### Step 6: Ingress (first pass, creates the ALB)

`k8s/base/ingress/ingress.yaml` has three placeholders. Replace them from the Terraform outputs and apply the result. The Load Balancer Controller (Part 2, Step 3) must already be running.

On a rebuild, `dns_app_fqdn` is still null at this point (Step 2 ran without the ALB variables), so `APP_HOST` is empty. That is expected. The Ingress still creates the ALB; the host rule is filled in during Step 8.

Run this from the repo root. The `sed` reads `k8s/base/ingress/ingress.yaml` relative to the current directory. If you run it elsewhere, `sed` fails and `kubectl apply` reports `error: no objects passed to apply`. Check with `pwd` and `test -f k8s/base/ingress/ingress.yaml` first.

```bash
cd terraform/environments/dev
export CERT_ARN="$(terraform output -raw dns_certificate_arn)"
export ALB_SG="$(terraform output -raw alb_sg_id)"
export APP_HOST="$(terraform output -raw dns_app_fqdn 2>/dev/null || true)"
cd ../../..

sed -e "s|REPLACE_ME_ACM_CERT_ARN|${CERT_ARN}|g" \
    -e "s|REPLACE_ME_ALB_SG_ID|${ALB_SG}|g" \
    -e "s|REPLACE_ME_APP_HOST|${APP_HOST}|g" \
    k8s/base/ingress/ingress.yaml | kubectl apply -f -
```

Wait for the ALB to be provisioned. The hostname appears in the `ADDRESS` column once it is ready (a few minutes):

```bash
kubectl get ingress -n petclinic-dev -w
```

### Step 7: Point DNS at the new ALB

The ALB is new, so it has a new DNS name. Read its hostname and zone ID, then add them to Terraform so the `petclinic-dev.{domain}` alias record is created:

```bash
export ALB_DNS="$(kubectl get ingress petclinic-api-gateway -n petclinic-dev -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')"
aws elbv2 describe-load-balancers --region eu-central-1 \
  --query "LoadBalancers[?DNSName=='${ALB_DNS}'].{dns:DNSName,zone:CanonicalHostedZoneId}" --output table
```

The table should show one row, with `dns` equal to the Ingress hostname. If it is empty, the ALB is not ready yet; wait and run it again.

Set `alb_dns_name` and `alb_zone_id` in `terraform/environments/dev/terraform.tfvars` (gitignored) from that output, then plan and apply:

```bash
cd terraform/environments/dev
terraform plan -out plan.out
terraform apply plan.out
```

The plan should only add the Route 53 alias record. Review it before applying. The `alb_zone_id` is the ALB's `CanonicalHostedZoneId`, not your Route 53 zone ID.

### Step 8: Set the host on the Ingress

Now that `dns_app_fqdn` is set, run the Step 6 `sed | kubectl apply` command again. The `APP_HOST` value is filled in this time, so the Ingress gets its host rule.

### Step 9: Route 53 check

The hosted zone is not destroyed, so its name servers and the registrar delegation stay as they are. The ACM wildcard certificate and its validation records are recreated by the apply and validate again automatically. Check that the certificate reaches `ISSUED`, and that the app record resolves:

```bash
aws acm describe-certificate --region eu-central-1 \
  --certificate-arn "$(terraform -chdir=terraform/environments/dev output -raw dns_certificate_arn)" \
  --query 'Certificate.Status' --output text
terraform -chdir=terraform/environments/dev output -raw dns_app_fqdn
```

### Step 10: Verify the environment

```bash
kubectl get deploy -n petclinic-dev
kubectl port-forward -n petclinic-dev svc/api-gateway 8080:8080
curl -fsS localhost:8080/actuator/health/readiness
```

Then check the GitHub Actions secrets are still correct: `AWS_ROLE_ARN` should be the `github_actions_role_arn` output, which is unchanged after a recreate because the role name and account are the same.

## Known gotchas

- **ALB blocks VPC destroy.** If the destroy fails on subnets or security groups, the ALB or its ENIs still exist. Run Part 1, Step 1, then retry the plan.
- **Empty ECR after recreate.** Repositories and images are destroyed together, and the new repositories are empty. Deploying before Part 2, Step 4 gives `ImagePullBackOff`.
- **Node count reverts.** A `terraform apply` sets the node group back to what the config says. Change the number in the config, not in the console, or the next apply undoes it.
- **EKS endpoint access.** After any IP change, update `eks_public_access_cidrs` and apply. Otherwise `kubectl` and `helm` time out.
- **Secrets are not recoverable.** The recovery window is 0, so `rds-credentials` and the OpenAI key are deleted immediately. The new RDS instance gets a new master password, which ESO syncs.
- **RDS data.** Without a manual snapshot, the data is gone. Restore from a snapshot only by creating a new instance; Terraform does not do this automatically.
- **Route 53 zone is kept.** Its name servers do not change, so the registrar needs no update. If the certificate stays `PENDING_VALIDATION`, check that the validation records were created in the zone.
- **OIDC role is short-lived.** The GitHub Actions role is destroyed with the environment, so GitHub builds fail between destroy and recreate. This is expected.
- **Keep `destroy.tfplan`, `plan.out` and `destroy.out` out of git.** They are gitignored, but delete them after use.
