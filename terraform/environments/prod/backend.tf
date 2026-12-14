# Remote state: S3 with DynamoDB locking (technical-spec.md#terraform-state-backend).
# The bucket name contains the AWS account ID, so it is NOT hardcoded here.
# Supply it at init time:
#   terraform init -backend-config="bucket=petclinic-terraform-state-<account-id>"
# The bootstrap script (scripts/bootstrap-state.sh) creates the bucket and lock table.
terraform {
  backend "s3" {
    key          = "petclinic/prod/terraform.tfstate"
    region       = "eu-central-1"
    use_lockfile = true
    encrypt      = true
  }
}
