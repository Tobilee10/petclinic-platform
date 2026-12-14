# RDS Database Initialization

**Last Updated:** 2026-12-14
**Backlog:** PETPLAT-24 (depends on PETPLAT-22 RDS module)

Purpose: defines how the shared `petclinic` MySQL database on RDS gets its tables and seed data, and in what order services must start. Applies to dev and prod (`{env}`).

## Table of Contents

- [RDS Database Initialization](#rds-database-initialization)
  - [Table of Contents](#table-of-contents)
  - [Strategy](#strategy)
  - [Database and Users](#database-and-users)
  - [Schema Scripts](#schema-scripts)
  - [Initialization Order](#initialization-order)
  - [Connection String](#connection-string)
  - [Verification](#verification)
  - [Security Notes](#security-notes)
  - [Open Items](#open-items)

## Strategy

Spring Boot initializes the schema itself on startup, using the `mysql` profile:

- `spring.sql.init.mode=always` runs `db/mysql/schema.sql` and `db/mysql/data.sql` from each service's classpath.
- Both scripts are idempotent: `schema.sql` uses `CREATE TABLE IF NOT EXISTS` and `data.sql` uses `INSERT IGNORE`. Pod restarts and re-deploys are safe.
- No manual SQL and no init container. Order is enforced by the deployment order (see [Initialization Order](#initialization-order)).

The `mysql` profile and `spring.sql.init.mode` are served by the config server, not by the app repo. **Confirm the values in the config repo before relying on this** (see [Open Items](#open-items)).

## Database and Users

| Item | Value |
|------|-------|
| Instance | `petclinic-{env}-mysql` (created by `terraform/modules/rds/`) |
| Database | `petclinic` (created by RDS via `db_name`; `schema.sql` also runs `CREATE DATABASE IF NOT EXISTS petclinic`) |
| Master user | `petclinic` (password in Secrets Manager: `petclinic/{env}/rds-credentials`) |
| Character set | `utf8mb4`, collation `utf8mb4_unicode_ci` (RDS parameter group) |

All three database-backed services (customers, visits, vets) share this one database. Cross-service foreign keys require it (`visits.pet_id` → `pets.id`).

## Schema Scripts

| Service | Tables | Script |
|---------|--------|--------|
| customers-service | `types`, `owners`, `pets` | `src/main/resources/db/mysql/schema.sql`, `data.sql` |
| vets-service | `vets`, `specialties`, `vet_specialties` | same paths in `spring-petclinic-vets-service` |
| visits-service | `visits` | same paths in `spring-petclinic-visits-service` |

Seven tables in total. Scripts live in the read-only app repo (`spring-petclinic-microservices`) and are not copied into this repo.

## Initialization Order

1. **customers-service** creates `pets`, which `visits` references.
2. **vets-service** (independent, any time after the database exists).
3. **visits-service** creates `visits` with a foreign key to `pets`. It must start after customers-service has initialized.

Dev: ArgoCD auto-sync applies the services together, so order is enforced with the `visits-service` readiness check, not with sync waves. Check that customers-service is `Ready` before visits-service rolls out.

Prod: sync customers-service first, verify `Ready`, then sync the rest (manual sync per ArgoCD convention).

## Connection String

```
jdbc:mysql://{rds-endpoint}:3306/petclinic
```

Get the endpoint from Terraform, not by hand:

```bash
cd terraform/environments/{env}
terraform output -raw rds_endpoint
```

The endpoint goes into the K8s ConfigMap as `SPRING_DATASOURCE_URL` (PETPLAT-35 / ConfigMap story). Credentials come from the `rds-credentials` ExternalSecret, never from the ConfigMap.

## Verification

Run from a debug pod in `petclinic-{env}` (the RDS SG only accepts connections from EKS nodes):

```bash
kubectl run mysql-debug --rm -i --tty --image=mysql:8 --restart=Never -- mysql -h your-rds-endpoint-P 3306 -u petclinic -p'your-password'

show databases;
SHOW VARIABLES LIKE 'character_set_server';
SHOW VARIABLES LIKE 'collation_server';
```

```bash
kubectl run mysql-check -n petclinic-{env} -it --rm --image=mysql:8 --restart=Never -- \
  mysql -h {rds-endpoint} -P 3306 -u petclinic -p -D petclinic -e "SHOW TABLES;"

```

Expected tables after all three services have started: `types`, `owners`, `pets`, `vets`, `specialties`, `vet_specialties`, `visits`.

Password: read it from Secrets Manager (`aws secretsmanager get-secret-value --secret-id petclinic/{env}/rds-credentials --query SecretString --output text`) and enter it at the prompt. Do not paste it into shell history or docs.

## Security Notes

- **Master password is stored in Terraform state (accepted risk).** `random_password`, `aws_db_instance.password` and the secret version all keep the value in state. `sensitive = true` only hides it in CLI output. Mitigations: the S3 state bucket uses SSE and versioning, public access is blocked, and the state is never committed (`*.tfstate` is gitignored). Anyone who can read the state bucket can read the master password, so restrict bucket access to the Terraform operators.
- **Transport is not enforced.** The parameter group does not set `require_secure_transport`; clients may connect without TLS. The RDS security group (3306 from the node SG only) is the compensating control.
- **Final snapshot names** (prod) are `petclinic-{env}-mysql-final-<timestamp>`, set at instance creation so repeated destroy/re-create cycles do not collide.
- **Prod deletion protection is off** by decision; prod still takes a final snapshot on destroy.

## Open Items

- **Config repo not checked here.** The `mysql` profile and `spring.sql.init.mode=always` are not in `spring-petclinic-microservices` (`application.yml` has no datasource or profile config). Confirm them in the config-server Git repo before the first deploy.
- **Connection test pending.** The "services can connect and tables exist" acceptance criterion needs a running EKS cluster and the PETPLAT-26 deploy. It is not verified yet.
