# Secrets Management

**Last Updated:** 2026-12-16

**Purpose:** How application secrets flow from Terraform into AWS Secrets Manager and then into Kubernetes Secrets via External Secrets Operator (ESO), how to rotate them, and how to add a new one. Covers dev; prod follows the same steps with `{env}=prod`.

Spec: [technical-spec.md#secrets-management](technical-spec.md#secrets-management), [#irsa-roles](technical-spec.md#irsa-roles). Backlog: PETPLAT-33 to PETPLAT-37.

## Table of Contents

- [Secrets Management](#secrets-management)
  - [Table of Contents](#table-of-contents)
  - [Architecture](#architecture)
  - [Secrets Inventory](#secrets-inventory)
  - [Set or Rotate a Secret Value](#set-or-rotate-a-secret-value)
  - [Install / Re-sync ESO](#install--re-sync-eso)
  - [Add a New Secret](#add-a-new-secret)
  - [Verify and Troubleshoot](#verify-and-troubleshoot)
  - [Enable the OpenAI key later](#enable-the-openai-key-later)
  - [Known gaps](#known-gaps)

## Architecture

```
Terraform (modules/secrets, modules/rds)
  └── aws_secretsmanager_secret(_version)   petclinic/{env}/*
        │
        ▼  IRSA: petclinic-{env}-eso-role (trust: external-secrets/external-secrets-sa)
        │        policy: GetSecretValue + DescribeSecret on the exact secret ARNs only
External Secrets Operator (namespace external-secrets)
  └── ClusterSecretStore aws-secrets-manager (aws / SecretsManager, jwt auth via external-secrets-sa)
        │       restricted to namespaces petclinic-dev|prod
        ▼  ExternalSecret (refreshInterval 1h), from the environment overlay
K8s Secret in petclinic-{env}  (rds-credentials, openai-api-key)
```

Layout:

| Path | Contents |
|------|----------|
| `k8s/base/external-secrets/` | Environment-agnostic store and ExternalSecret bases (placeholder `{env}`; do not apply directly) |
| `k8s/overlays/{dev,prod}/external-secrets/` | Sets namespace and the `{env}` segment; this is what gets applied |
| `scripts/install-external-secrets.sh` | Installs ESO (verified chart) and applies the overlay |

## Secrets Inventory

| Secret (Secrets Manager) | Format | Owner | K8s Secret (petclinic-{env}) | Rotation counter |
|---|---|---|---|---|
| `petclinic/{env}/rds-credentials` | JSON `username`, `password` | rds module (PETPLAT-23) | `rds-credentials` (`username`, `password`) | none (random password in RDS module) |
| `petclinic/{env}/openai-api-key` | Plaintext. **Optional**: created only when `create_openai_api_key = true` (currently off in dev) | secrets module (PETPLAT-33) | `openai-api-key` (`OPENAI_API_KEY`), not synced yet | `openai_api_key_version` |
| `petclinic/{env}/config-server/git-credentials` | JSON `username`, `password` (optional, `create_config_server_git = true`) | secrets module | not synced yet | `config_server_git_version` |

**Terraform state:** the OpenAI and Git values are ephemeral and sent through write-only arguments. They are **not** stored in state or in plan files. The RDS master password is still in state (see [Known gaps](#known-gaps)).

## Set or Rotate a Secret Value

Values are never written to a file in the repo. Read them from the terminal or your password manager:

```bash
cd terraform/environments/dev
read -rs TF_VAR_openai_api_key && export TF_VAR_openai_api_key   # paste the key; not echoed, not in shell history
terraform plan -out plan.out      # expect the openai secret version to be updated
terraform apply plan.out
unset TF_VAR_openai_api_key
```

To **rotate**, change the value and bump the counter so Terraform writes a new version. Set the counter in `terraform/environments/dev/terraform.tfvars` (gitignored), or pass `-var openai_api_key_version=2`:

```bash
read -rs TF_VAR_openai_api_key && export TF_VAR_openai_api_key
terraform plan -out plan.out -var openai_api_key_version=2
terraform apply plan.out
unset TF_VAR_openai_api_key
```

ESO picks up the new value within `refreshInterval` (1h). To force it sooner:

```bash
kubectl -n petclinic-dev annotate externalsecret openai-api-key force-sync=$(date +%s) --overwrite
```

The old key stays in Secrets Manager as a previous version (`AWSPREVIOUS`) until it ages out. Revoke the old key at OpenAI after the rotation is verified.

## Install / Re-sync ESO

Prerequisites (run once, in order):

```bash
# 1. AWS credentials for the target account
aws sts get-caller-identity

# 2. Terraform initialized against the remote state (needed before any plan/output)
cd terraform/environments/dev
terraform init -input=false -backend-config="bucket=petclinic-terraform-state-$(aws sts get-caller-identity --query Account --output text)"
cd ../../..

# 3. The dev Terraform environment applied (creates the EKS cluster and the ESO role)
#    See "Set or Rotate a Secret Value" for the plan/apply steps.

# 4. kubectl pointed at the cluster, and the app namespace created
aws eks update-kubeconfig --name petclinic-dev --region eu-central-1
kubectl apply -f k8s/base/namespaces.yaml
```

Then install ESO:

```bash
helm repo add external-secrets https://charts.external-secrets.io --force-update
helm search repo external-secrets/external-secrets --versions | head -5   # confirm 2.15.0 is listed
scripts/install-external-secrets.sh --env dev --chart-version 2.15.0
```

The script downloads the chart, verifies its SHA-256 against the value recorded in the script, renders it with `helm template`, applies it with `kubectl apply --server-side`, applies `k8s/overlays/dev/external-secrets`, and waits for each ExternalSecret to be `Ready`. It is idempotent. For prod it asks for confirmation.

## Add a New Secret

Example: `petclinic/dev/example-api-key`, exposed as `EXAMPLE_API_KEY`.

1. **Terraform input:** in `terraform/modules/secrets/variables.tf`, add an ephemeral, sensitive variable and a `*_version` counter. In `variables.tf` for dev, add the root variable with the same settings.

   ```hcl
   variable "example_api_key" {
     description = "Example API key. Ephemeral and sensitive."
     type        = string
     sensitive   = true
     ephemeral   = true
   }
   ```

2. **Terraform resource:** in `terraform/modules/secrets/main.tf`, create the secret and a version using `secret_string_wo` (write-only). Add its ARN to `eso_readable_secret_arns` so ESO can read it. Add an output for the ARN.

   ```hcl
   resource "aws_secretsmanager_secret_version" "example_api_key" {
     secret_id                = aws_secretsmanager_secret.example_api_key.id
     secret_string_wo         = var.example_api_key
     secret_string_wo_version = var.example_api_key_version
   }
   ```

3. **Plan and apply** (see [Set or Rotate](#set-or-rotate-a-secret-value)).

4. **Overlay:** add the ExternalSecret to the base (`k8s/base/external-secrets/example-api-key.yaml`, key `petclinic/ENV/example-api-key`), list it in `k8s/base/external-secrets/kustomization.yaml`, and add a patch to `k8s/overlays/{dev,prod}/external-secrets/kustomization.yaml` that sets the namespace and key (copy an existing patch).

5. **Validate and apply** (ESO CRDs must already be installed):

   ```bash
   kubectl kustomize k8s/overlays/dev/external-secrets > /dev/null
   kubectl apply -k k8s/overlays/dev/external-secrets
   kubectl -n petclinic-dev wait --for=condition=Ready externalsecret/example-api-key --timeout=3m
   ```

**IAM:** the ESO role reads only the exact ARNs in `eso_readable_secret_arns`. Adding a secret without adding its ARN there fails with `AccessDenied` at sync time. Do not replace the exact ARNs with a prefix wildcard.

## Verify and Troubleshoot

```bash
kubectl get clustersecretstore aws-secrets-manager
kubectl -n petclinic-dev get externalsecret
kubectl -n petclinic-dev get secret rds-credentials openai-api-key

kubectl get externalsecret -n petclinic-dev
kubectl get secret -n petclinic-dev
kubectl get pods -n external-secrets
kubectl get clustersecretstore

kubectl get secret rds-credentials -n petclinic-dev  -o jsonpath='{.data.username}' | base64 -d #| wc -c

kubectl get secret rds-credentials -n petclinic-dev  -o jsonpath='{.data.username}' | base64 -d | wc -c
```

Check a single value's length without printing it:

```bash
kubectl -n petclinic-dev get secret openai-api-key -o jsonpath='{.data.OPENAI_API_KEY}' | base64 -d | wc -c
```

A failing ExternalSecret shows its reason under `status.conditions`:

```bash
kubectl -n petclinic-dev describe externalsecret <name>
```

| Symptom | Likely cause |
|---------|--------------|
| `AccessDenied` on sync | Secret ARN missing from `eso_readable_secret_arns`, or the ESO ServiceAccount is not annotated with the role ARN |
| `ResourceNotFound` | Wrong secret name or `{env}` segment in the overlay, or the value was never applied |
| ClusterSecretStore not `Ready` | Store's JWT auth cannot assume the role (check the role trust, the OIDC URL, and `external-secrets-sa`) |
| ExternalSecret rejected with "store not found" in a namespace | Namespace is not `petclinic-dev|prod` (the store's condition) |

## Enable the OpenAI key later

The OpenAI key is off by default because it is paid API usage. The dev overlay does not sync it yet. To enable it:

1. Get a key from the OpenAI dashboard (API keys page) and keep it in your password manager.
2. Set the flag in `terraform/environments/dev/terraform.tfvars` (gitignored): `create_openai_api_key = true`.
3. Set the value from the terminal (hidden input) and plan/apply:

   ```bash
   read -rsp "OpenAI key (hidden): " TF_VAR_openai_api_key; echo; export TF_VAR_openai_api_key
   cd terraform/environments/dev
   terraform plan -out plan.out
   terraform apply plan.out
   unset TF_VAR_openai_api_key
   ```

4. Add the ExternalSecret to the dev overlay: in `k8s/overlays/dev/external-secrets/kustomization.yaml`, add `../../../base/external-secrets/openai-api-key.yaml` under `resources`, and a patch that sets the namespace to `petclinic-dev` and the key to `petclinic/dev/openai-api-key` (copy the rds-credentials patch pattern).
5. Add `openai-api-key` to `SYNCED_SECRETS` in `scripts/install-external-secrets.sh`, then apply: `kubectl apply -k k8s/overlays/dev/external-secrets`.

The genai-service needs `OPENAI_API_KEY` from the `openai-api-key` Secret. It is not deployed yet.

## Known gaps

- **RDS master password in state:** the rds module's `random_password` is stored in state (encrypted S3 bucket, SSE-S3). `aws_db_instance.password_wo` and an ephemeral `random_password` exist in the locked providers, but switching the live instance and its secret version to write-only needs a coordinated password change, or the app loses DB access. Do it as a planned migration. The better fix is `manage_master_user_password`, which also changes the secret name. Not yet done.
- **Shared RDS master credentials:** every service's namespace receives the master user and password. Per-service database users with least privilege are the target state. Not yet done.
- **State bucket:** SSE-S3, not a KMS key, and no TLS-only bucket policy yet. Hardening is a follow-up.
