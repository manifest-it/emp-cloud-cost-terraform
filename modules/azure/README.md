# Azure Cloud Cost Connector Module

This module imports an immutable, signed Azure collector image from JFrog into
a customer-owned Azure Container Registry. It deploys the image as two
Container Apps Jobs: a daily job and a backfill job. The collector reads the
Cost Management Query API at billing-account scope (EA or MCA) and sends cost
metrics outbound to the configured EMP API. It exposes no inbound endpoint.

## Architecture

```text
Container Apps Environment (Consumption profile, no ingress)
  <prefix>-agent      Schedule trigger "0 10 * * *" UTC   --mode=daily
                      replicaTimeout 1800 s, retryLimit 1, COLLECTOR_JOB_ROLE=daily
  <prefix>-backfill   Manual trigger (no schedule)        --mode=backfill ...
                      replicaTimeout 7200 s, retryLimit 0, COLLECTOR_JOB_ROLE=backfill
  -> pre-created user-assigned managed identity (billing role granted before apply)
  -> management.azure.com Microsoft.CostManagement/query
  -> EMP API /client/cost over HTTPS
  -> logs to a module-owned Log Analytics workspace

Terraform workstation
  -> download exact OCI archive from JFrog
  -> verify SHA-256 and keyless Sigstore bundle
  -> import into the module's ACR and lock the version tag
  -> when backfill_enabled: start the backfill job (Microsoft.App/jobs start)
```

The default `resource_prefix` is `emp-azure-cloud-cost`, so the jobs are
`emp-azure-cloud-cost-agent` and `emp-azure-cloud-cost-backfill`. Container
Apps job names are limited to 32 characters.

## Resources and permissions

The module creates a Log Analytics workspace, a Basic ACR (admin and anonymous
pull disabled), an `AcrPull` role assignment for the managed identity on that
registry, a Container Apps environment and the two jobs. It does not create
the resource group, the managed identity, networking or a public endpoint.

The Terraform identity needs to manage those resources in the resource group
and to create role assignments on the registry (for example Owner, or
Contributor plus Role Based Access Control Administrator). When
`backfill_enabled` is true, it also needs `Microsoft.App/jobs/start/action` on
the backfill job, which Contributor includes.

The runtime identity receives only `AcrPull` on the registry from this module,
plus the billing role below. The `mit_api_key` is stored as a Container Apps
job secret and injected as `MIT_API_KEY`.

## Prerequisites

- Terraform 1.6 or newer
- An existing resource group in the deployment subscription
- `azurerm` and `azapi` providers configured by the calling root module
- `az`, `cosign`, `crane`, `curl`, `jq`, `shasum`, and `tar`
- A short-lived JFrog token with read access to
  `mit-cloud-cost-agent/azure/<artifact_version>/`

### Managed identity and billing role (before apply)

Billing roles are not Azure RBAC, so Terraform's Owner rights cannot grant
them. Create the identity first and have a billing administrator grant the role
before `terraform apply`:

```bash
az identity create --resource-group <rg> --name emp-azure-cloud-cost-agent-id
az identity show --resource-group <rg> --name emp-azure-cloud-cost-agent-id \
  --query '{id:id, principalId:principalId}'
```

| Agreement | Billing role for the identity's principal ID |
| --- | --- |
| EA | Enrollment reader, assigned on the enrollment through the REST `billingRoleAssignments` API (the EA portal cannot select service principals) |
| MCA | Billing account reader (Cost Management + Billing → Access control (IAM), or REST) |

Allow a few minutes for propagation. Without the role, the collector fails
with `billing role missing for principal <id> on billing account <id>`.

Authenticate Terraform and the `az` CLI used by the import helper, then export
the JFrog token:

```bash
az login
export JFROG_ACCESS_TOKEN="<read-only-token>"
```

## Usage

Pin the module repository and collector image independently:

```hcl
module "manifest_cloud_cost_azure" {
  source = "git::https://github.com/manifest-it/emp-cloud-cost-terraform.git//modules/azure?ref=azure-terraform-v<module-version>"

  resource_group_name = "customer-cost-connector-rg"
  managed_identity_id = "/subscriptions/<sub>/resourceGroups/customer-cost-connector-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/emp-azure-cloud-cost-agent-id"
  billing_account_id  = "12345678" # EA, or "<guid>:<guid>_YYYY-MM-DD" for MCA

  artifact_version      = "0.1.0"
  jfrog_artifactory_url = "https://manifestit.jfrog.io/artifactory"
  jfrog_repository      = "mit-cloud-cost-agent"

  empirik_api_url  = "https://customer.api.manifestit.tech/client/cost"
  org_key          = "customer-org-key"
  cost_source_id   = var.cost_source_id
  mit_api_key      = var.mit_api_key
  environment_name = "production"
}
```

See [`../../examples/azure`](../../examples/azure) and
[`terraform.tfvars.example`](terraform.tfvars.example) for a complete caller
shape. Then run:

```bash
terraform init
terraform plan -out=connector.tfplan
terraform apply connector.tfplan
unset JFROG_ACCESS_TOKEN
```

`billing_account_id` must be EA (digits) or MCA
(`<guid>:<guid>_YYYY-MM-DD`). `subscription_allowlist` and
`subscription_denylist` accept subscription GUIDs and `others`, which covers
charges without a subscription.

## Cost source

The UI must provide `cost_source_id`: the numeric `id` returned by Cost Source
Create or Update. Terraform injects it as `COST_SOURCE_ID`, and the collector
sends it as `Mit-Cost-Source-Id`.

`JFROG_ACCESS_TOKEN` is read only by the local import helper. It is never a
Terraform input, stored in state or deployed to Azure. The API key is marked
sensitive and stored as a job secret, but its value is present in Terraform
state. Use an encrypted, access-controlled remote backend.

## Operation

The daily job runs at `0 10 * * *` UTC and evaluates N-2 by default. Start it
manually with:

```bash
az containerapp job start --resource-group <rg> \
  --name "$(terraform output -raw daily_job_name)"
```

Logs are in the module's Log Analytics workspace, with 30-day retention by
default. Run the `log_query` output in the workspace to follow both jobs.

## Historical backfill

| Job | When | Arguments |
| --- | --- | --- |
| `<prefix>-agent` | `schedule_expression` (daily) | `--mode=daily` |
| `<prefix>-backfill` | Started by `terraform apply` when `backfill_enabled`, or manually | `--mode=backfill --days=N`, or `--start-date`/`--end-date` |

```hcl
backfill_enabled = true # backfill_days (default 15) ending at N-2

# Or an explicit inclusive range of at most 184 dates (end must be <= N-2):
# backfill_start_date = "2026-06-01"
# backfill_end_date   = "2026-11-28"

# backfill_run_id          = ""   # change to start the same range again
# backfill_timeout_seconds = 7200 # replicaTimeout of the backfill job
```

Lifecycle:

- The backfill job is always deployed, and its template stores the configured
  range. When `backfill_enabled` is true, `apply` starts one execution of it
  through `azapi_resource_action` after the job is updated. The execution name
  is in the `backfill_execution_name` output.
- `apply` does not wait for the execution to finish. Check the result in the
  job's execution history or logs.
- Later applies, including collector upgrades and schedule or timeout changes,
  do not start the backfill again. It starts again only when the range
  (`backfill_start_date`, `backfill_end_date` or, without dates,
  `backfill_days`) or `backfill_run_id` changes, or when `backfill_enabled` is
  turned off and on again.
- Terraform validates dates, order, the 184-day limit and end ≤ N-2 during
  plan. The collector processes the range in monthly chunks.
- The backfill job has no retries because a retry would replay the whole
  range. If it reaches its soft deadline (`backfill_timeout_seconds` − 300 s),
  it logs `resume_from`. Resume by setting `backfill_start_date` to that date,
  keeping the original end date, and applying again. The
  `backfill_start_command` output starts the saved range again without
  Terraform. EMP pushes are idempotent, so overlapping days are safe.
- Do not run the backfill job with `--mode=daily`. The collector refuses modes
  that do not match `COLLECTOR_JOB_ROLE`.

## Versioning

Pin an `azure-terraform-vX.Y.Z` repository tag in `source` and set
`artifact_version` to an immutable collector version. Imported ACR tags are
locked against writes and deletion. If the tag already exists with a different
digest, the import fails. Upgrade the module and the collector independently,
and review the plan before applying.
