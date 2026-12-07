# Azure connector example

This example deploys the Azure cloud cost collector as two Container Apps Jobs:
a scheduled daily job and a backfill job with no schedule. Copy it into a separate
root module and pin the module source to a released `azure-terraform-vX.Y.Z`
tag before deployment.

See `modules/azure/README.md` for prerequisites, including the pre-created
managed identity and the billing role that must be granted before
`terraform apply`, required inputs, manual execution, and secure state
requirements.

The example exposes `backfill_enabled` (default `false`), `backfill_start_date`,
`backfill_end_date` and `backfill_run_id`. When enabled, `terraform apply` starts
the backfill job once and does not wait for it to finish. Omitting both dates
backfills 15 inclusive dates ending at N-2. Supply both dates for an explicit
range of at most 184 dates. Later applies do not start the backfill again unless
the range or `backfill_run_id` changes.
