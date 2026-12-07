mock_provider "azurerm" {
  mock_data "azurerm_resource_group" {
    defaults = {
      id       = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/customer-cost-rg"
      location = "westeurope"
    }
  }

  mock_data "azurerm_user_assigned_identity" {
    defaults = {
      client_id    = "11111111-1111-1111-1111-111111111111"
      principal_id = "22222222-2222-2222-2222-222222222222"
    }
  }
}

mock_provider "azapi" {}

mock_provider "time" {}

variables {
  resource_group_name   = "customer-cost-rg"
  managed_identity_id   = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/customer-cost-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/emp-azure-cloud-cost-agent-id"
  billing_account_id    = "12345678"
  artifact_version      = "0.1.0"
  jfrog_artifactory_url = "https://example.jfrog.io/artifactory"
  jfrog_repository      = "cloud-cost-connectors"
  empirik_api_url       = "https://api.manifestit.tech/client/cost"
  org_key               = "test-org"
  cost_source_id        = 42
  mit_api_key           = "<API_KEY_PLACEHOLDER>"
  environment_name      = "production"
}

run "plans_least_privilege_connector" {
  command = plan

  assert {
    condition     = azurerm_container_app_job.daily.name == "emp-azure-cloud-cost-agent" && azurerm_container_app_job.backfill.name == "emp-azure-cloud-cost-backfill"
    error_message = "Jobs must be named <prefix>-agent and <prefix>-backfill."
  }

  assert {
    condition     = azurerm_container_app_job.daily.schedule_trigger_config[0].cron_expression == "0 10 * * *" && length(azurerm_container_app_job.daily.manual_trigger_config) == 0
    error_message = "The daily job must run on the 10:00 UTC schedule."
  }

  assert {
    condition     = length(azurerm_container_app_job.backfill.manual_trigger_config) == 1 && length(azurerm_container_app_job.backfill.schedule_trigger_config) == 0
    error_message = "The backfill job must have a manual trigger and no schedule."
  }

  assert {
    condition     = azurerm_container_app_job.daily.replica_timeout_in_seconds == 1800 && azurerm_container_app_job.daily.replica_retry_limit == 1
    error_message = "The daily job must default to a 1800 s timeout and one retry."
  }

  assert {
    condition     = azurerm_container_app_job.backfill.replica_timeout_in_seconds == 7200 && azurerm_container_app_job.backfill.replica_retry_limit == 0
    error_message = "The backfill job must default to a 7200 s timeout and never retry."
  }

  assert {
    condition     = azurerm_container_app_job.daily.template[0].container[0].args == tolist(["--mode=daily"]) && azurerm_container_app_job.daily.template[0].container[0].command == null
    error_message = "The daily job must set only args, never command."
  }

  assert {
    condition     = azurerm_container_app_job.backfill.template[0].container[0].command == null
    error_message = "The backfill job must set only args, never command."
  }

  assert {
    condition     = azurerm_container_app_job.daily.template[0].container[0].cpu == 0.5 && azurerm_container_app_job.daily.template[0].container[0].memory == "1Gi"
    error_message = "Jobs must default to 0.5 vCPU and 1 GiB."
  }

  assert {
    condition     = one([for env in azurerm_container_app_job.daily.template[0].container[0].env : env if env.name == "COLLECTOR_JOB_ROLE"]).value == "daily" && one([for env in azurerm_container_app_job.backfill.template[0].container[0].env : env if env.name == "COLLECTOR_JOB_ROLE"]).value == "backfill"
    error_message = "Each job must declare its role for the collector's mode guard."
  }

  assert {
    condition     = one([for env in azurerm_container_app_job.daily.template[0].container[0].env : env if env.name == "RUN_SOFT_DEADLINE_SECONDS"]).value == "1500" && one([for env in azurerm_container_app_job.backfill.template[0].container[0].env : env if env.name == "RUN_SOFT_DEADLINE_SECONDS"]).value == "6900"
    error_message = "The soft deadline must be the replica timeout minus 300 s."
  }

  assert {
    condition     = one([for env in azurerm_container_app_job.daily.template[0].container[0].env : env if env.name == "AZURE_CLIENT_ID"]).value == "11111111-1111-1111-1111-111111111111"
    error_message = "AZURE_CLIENT_ID must come from the pre-created managed identity."
  }

  assert {
    condition     = one([for env in azurerm_container_app_job.daily.template[0].container[0].env : env if env.name == "TIMEZONE"]).value == "UTC"
    error_message = "The collector requires UTC."
  }

  assert {
    condition     = one([for env in azurerm_container_app_job.daily.template[0].container[0].env : env if env.name == "COST_SOURCE_ID"]).value == "42"
    error_message = "COST_SOURCE_ID must be passed to the collector."
  }

  assert {
    condition     = one([for env in azurerm_container_app_job.daily.template[0].container[0].env : env if env.name == "MIT_API_KEY"]).secret_name == "mit-api-key" && one([for env in azurerm_container_app_job.daily.template[0].container[0].env : env if env.name == "MIT_API_KEY"]).value == null
    error_message = "MIT_API_KEY must be injected from a job secret."
  }

  assert {
    condition     = azurerm_container_app_job.daily.identity[0].identity_ids == toset([var.managed_identity_id]) && azurerm_container_app_job.daily.registry[0].identity == var.managed_identity_id
    error_message = "The daily job must run and pull as the pre-created managed identity."
  }

  assert {
    condition     = azurerm_container_app_job.backfill.identity[0].identity_ids == toset([var.managed_identity_id]) && azurerm_container_app_job.backfill.registry[0].identity == var.managed_identity_id
    error_message = "The backfill job must run and pull as the pre-created managed identity."
  }

  assert {
    condition     = azurerm_role_assignment.acr_pull.role_definition_name == "AcrPull" && azurerm_role_assignment.acr_pull.principal_id == "22222222-2222-2222-2222-222222222222"
    error_message = "The identity must receive only AcrPull on the module's registry."
  }

  assert {
    condition     = !azurerm_container_registry.collector.admin_enabled && !azurerm_container_registry.collector.anonymous_pull_enabled
    error_message = "The registry must not allow admin or anonymous access."
  }

  assert {
    condition     = azurerm_log_analytics_workspace.collector.retention_in_days == 30
    error_message = "Log retention must be bounded."
  }

  assert {
    condition     = azurerm_container_app_environment.collector.location == "westeurope"
    error_message = "Resources must default to the resource group's location."
  }
}

run "backfill_disabled_by_default" {
  command = plan

  assert {
    condition     = length(terraform_data.backfill_trigger) == 0 && length(azapi_resource_action.backfill_start) == 0
    error_message = "No backfill may start unless backfill_enabled is true."
  }

  assert {
    condition     = output.backfill_execution_name == null
    error_message = "backfill_execution_name must be null when backfill is disabled."
  }

  assert {
    condition     = azurerm_container_app_job.backfill.template[0].container[0].args == tolist(["--mode=backfill", "--days=15"])
    error_message = "The backfill job must still be deployed for manual starts."
  }
}

run "backfill_default_range" {
  command = plan

  variables {
    backfill_enabled = true
  }

  assert {
    condition     = azurerm_container_app_job.backfill.template[0].container[0].args == tolist(["--mode=backfill", "--days=15"])
    error_message = "Without dates, the backfill must cover backfill_days ending at N-2."
  }

  assert {
    condition     = terraform_data.backfill_trigger[0].triggers_replace == { args = "--mode=backfill --days=15", run_id = "" }
    error_message = "Only the backfill range and run ID may start the backfill again."
  }

  assert {
    condition     = azapi_resource_action.backfill_start[0].action == "start" && azapi_resource_action.backfill_start[0].body == null
    error_message = "The backfill must be started with an empty body so the saved template is used."
  }

  assert {
    condition     = azurerm_container_app_job.daily.template[0].container[0].args == tolist(["--mode=daily"])
    error_message = "Enabling backfill must not change the daily job."
  }
}

run "backfill_explicit_range" {
  command = plan

  variables {
    backfill_enabled    = true
    backfill_start_date = "2026-06-01"
    backfill_end_date   = "2026-11-28"
  }

  assert {
    condition     = azurerm_container_app_job.backfill.template[0].container[0].args == tolist(["--mode=backfill", "--start-date=2026-06-01", "--end-date=2026-11-28"])
    error_message = "Explicit dates must be saved in the backfill job template."
  }

  assert {
    condition     = terraform_data.backfill_trigger[0].triggers_replace == { args = "--mode=backfill --start-date=2026-06-01 --end-date=2026-11-28", run_id = "" }
    error_message = "Changing the backfill dates must start the backfill again."
  }
}

# Plan-only: replacement depends only on triggers_replace, so equal triggers
# after unrelated changes mean the backfill is not started again.
run "unrelated_change_does_not_replay_backfill" {
  command = plan

  variables {
    backfill_enabled         = true
    backfill_start_date      = "2026-06-01"
    backfill_end_date        = "2026-11-28"
    artifact_version         = "0.2.0"
    backfill_timeout_seconds = 3600
    timeout_seconds          = 1200
    schedule_expression      = "0 6 * * *"
    backfill_days            = 30
  }

  assert {
    condition     = terraform_data.backfill_trigger[0].triggers_replace == { args = "--mode=backfill --start-date=2026-06-01 --end-date=2026-11-28", run_id = "" }
    error_message = "Upgrades and unrelated changes must not start the backfill again."
  }
}

run "run_id_restarts_backfill" {
  command = plan

  variables {
    backfill_enabled = true
    backfill_run_id  = "2026-12-02-retry"
  }

  assert {
    condition     = terraform_data.backfill_trigger[0].triggers_replace.run_id == "2026-12-02-retry"
    error_message = "Changing backfill_run_id must start the saved backfill again."
  }
}

run "supports_184_day_backfill" {
  command = plan

  variables {
    backfill_enabled    = true
    backfill_start_date = "2025-07-01"
    backfill_end_date   = "2025-12-31"
  }
}

run "supports_mca_billing_account" {
  command = plan

  variables {
    billing_account_id = "aaaa0a0a-bb1b-cc2c-dd3d-eeeeee4e4e4e:ffff5f5f-aa6a-bb7b-cc8c-dddddd9d9d9d_2019-05-31"
    subscription_allowlist = [
      "00000000-0000-0000-0000-000000000123",
      "others",
    ]
  }

  assert {
    condition     = one([for env in azurerm_container_app_job.daily.template[0].container[0].env : env if env.name == "AZURE_BILLING_ACCOUNT_ID"]).value == var.billing_account_id
    error_message = "The MCA billing account ID must be passed unchanged."
  }

  assert {
    condition     = one([for env in azurerm_container_app_job.daily.template[0].container[0].env : env if env.name == "SUBSCRIPTION_ALLOWLIST"]).value == "00000000-0000-0000-0000-000000000123,others"
    error_message = "The allowlist must be passed as a comma-separated list."
  }
}

run "memory_follows_cpu" {
  command = plan

  variables {
    cpu = 1
  }

  assert {
    condition     = azurerm_container_app_job.daily.template[0].container[0].memory == "2Gi"
    error_message = "Memory must be twice the vCPU in Gi."
  }
}

run "rejects_backfill_over_184_days" {
  command = plan

  variables {
    backfill_enabled    = true
    backfill_start_date = "2025-06-30"
    backfill_end_date   = "2025-12-31"
  }

  expect_failures = [azurerm_container_app_job.backfill]
}

run "rejects_backfill_without_start" {
  command = plan

  variables {
    backfill_enabled  = true
    backfill_end_date = "2026-09-30"
  }

  expect_failures = [azurerm_container_app_job.backfill]
}

run "rejects_reversed_backfill_range" {
  command = plan

  variables {
    backfill_enabled    = true
    backfill_start_date = "2026-09-30"
    backfill_end_date   = "2026-09-01"
  }

  expect_failures = [azurerm_container_app_job.backfill]
}

run "rejects_backfill_after_evaluation_date" {
  command = plan

  variables {
    backfill_enabled    = true
    backfill_start_date = "2099-01-01"
    backfill_end_date   = "2099-01-31"
  }

  expect_failures = [terraform_data.backfill_trigger]
}

run "rejects_invalid_backfill_days" {
  command = plan

  variables {
    backfill_days = 185
  }

  expect_failures = [var.backfill_days]
}

run "rejects_short_timeouts" {
  command = plan

  variables {
    timeout_seconds          = 300
    backfill_timeout_seconds = 599
  }

  expect_failures = [var.timeout_seconds, var.backfill_timeout_seconds]
}

run "rejects_invalid_start_date" {
  command = plan

  variables {
    backfill_start_date = "2026-02-30"
  }

  expect_failures = [var.backfill_start_date]
}

run "rejects_invalid_identifiers" {
  command = plan

  variables {
    billing_account_id  = "not-an-account"
    managed_identity_id = "/subscriptions/x/resourceGroups/rg/providers/Microsoft.Compute/virtualMachines/vm"
    resource_prefix     = "emp-azure-cloud-cost-agent"
    subscription_denylist = [
      "Production",
    ]
  }

  expect_failures = [var.billing_account_id, var.managed_identity_id, var.resource_prefix, var.subscription_denylist]
}

run "rejects_invalid_cpu" {
  command = plan

  variables {
    cpu = 3
  }

  expect_failures = [var.cpu]
}

run "rejects_lookalike_ingestion_domain" {
  command = plan

  variables {
    empirik_api_url = "https://manifestit.tech.example.com/client/cost"
  }

  expect_failures = [var.empirik_api_url]
}

run "rejects_empty_api_key" {
  command = plan

  variables {
    mit_api_key = ""
  }

  expect_failures = [var.mit_api_key]
}
