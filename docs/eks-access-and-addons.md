# EKS Access and Add-ons

**Last Updated:** 2026-12-09

**Purpose:** How to get kubectl access to the petclinic EKS clusters, how to grant access to more users or roles, and how to upgrade the pinned managed add-ons.

**Module:** `terraform/modules/eks/` · **Specs:** [EKS Cluster](technical-spec.md#eks-cluster), [IRSA Roles](technical-spec.md#irsa-roles) · **Stories:** PETPLAT-14, PETPLAT-84

## Contents

1. [Get kubectl access](#1-get-kubectl-access)
2. [Grant access to another user or role](#2-grant-access-to-another-user-or-role)
3. [Upgrade managed add-ons](#3-upgrade-managed-add-ons)

---

## 1. Get kubectl access

The IAM principal that runs `terraform apply` is granted cluster-admin automatically (`bootstrap_cluster_creator_admin_permissions = true`). Nothing else is needed.

Replace `{env}` with `dev` or `prod`:

```bash
terraform -chdir=terraform/environments/{env} output -raw eks_kubeconfig_command | bash
kubectl get nodes
```

The output command is `aws eks update-kubeconfig --name petclinic-{env} --region eu-central-1`.

Expected result: 2 nodes in `Ready` state.

---

## 2. Grant access to another user or role

Add an entry to `additional_access_entries` in the environment's `main.tf` (or pass it from the environment, following the `module "eks"` call), then plan and apply.

```hcl
module "eks" {
  # ...existing arguments...

  additional_access_entries = {
    "ci-readonly" = {
      principal_arn = "arn:aws:iam::<account-id>:role/<role-name>"
      policy_arn    = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSViewPolicy"
    }
  }
}
```

Available policies:

| Policy ARN suffix | Access |
|-------------------|--------|
| `AmazonEKSViewPolicy` | Read-only across the cluster |
| `AmazonEKSEditPolicy` | Create and modify most resources |
| `AmazonEKSClusterAdminPolicy` | Full cluster-admin |

Steps:

```bash
cd terraform/environments/{env}
terraform plan -out plan.out
terraform apply plan.out
```

**Verify:** `aws eks list-access-entries --cluster-name petclinic-{env} --region eu-central-1` lists the new principal.

**Rollback:** remove the map entry, plan, and apply. Terraform deletes the access entry and its policy association.

Do not put account IDs or personal ARNs in files that are committed. Keep them in the gitignored `terraform.tfvars`, or pass them from a local-only override file.

---

## 3. Upgrade managed add-ons

Add-on versions are pinned in `var.addon_versions` in `terraform/modules/eks/variables.tf`. They are never `latest`.

1. Find a version compatible with the cluster Kubernetes version (1.37):

   ```bash
   aws eks describe-addon-versions --region eu-central-1 --kubernetes-version 1.37 \
     --addon-name coredns \
     --query 'addons[0].addonVersions[].addonVersion' --output text
   ```

   Replace `coredns` with `kube-proxy`, `vpc-cni`, or `aws-ebs-csi-driver` as needed.

2. Change the pinned version in `terraform/modules/eks/variables.tf`.

3. Plan and review. Check that only the `aws_eks_addon` resource changes:

   ```bash
   cd terraform/environments/{env}
   terraform fmt -recursive && terraform validate
   terraform plan -out plan.out
   ```

4. Apply the saved plan:

   ```bash
   terraform apply plan.out
   ```

5. Verify:

   ```bash
   kubectl get pods -n kube-system
   aws eks describe-addon --cluster-name petclinic-{env} --addon-name <addon> --region eu-central-1 --query 'addon.addonVersion'
   ```

**Conflict policy:** add-ons are created with `resolve_conflicts_on_create = OVERWRITE` (adopts the self-managed add-ons from cluster creation) and `resolve_conflicts_on_update = PRESERVE` (keeps manual configuration changes on update).

**Rollback:** set the previous version back in `var.addon_versions`, then plan and apply. Check the add-on's version compatibility before a downgrade.
