data "azurerm_resource_group" "this" {
  name = var.resource_group_name
}

data "azurerm_user_assigned_identity" "runtime" {
  name                = local.identity_name
  resource_group_name = local.identity_resource_group
}

locals {
  identity_parts          = regex("(?i)^/subscriptions/([^/]+)/resourceGroups/([^/]+)/providers/Microsoft\\.ManagedIdentity/userAssignedIdentities/([^/]+)$", var.managed_identity_id)
  identity_resource_group = local.identity_parts[1]
  identity_name           = local.identity_parts[2]

  location                = coalesce(var.location, data.azurerm_resource_group.this.location)
  daily_job_name          = "${var.resource_prefix}-agent"
  backfill_job_name       = "${var.resource_prefix}-backfill"
  environment_name        = "${var.resource_prefix}-env"
  workspace_name          = "${var.resource_prefix}-logs"
  registry_name           = coalesce(var.container_registry_name, "${replace(var.resource_prefix, "-", "")}${substr(sha1(data.azurerm_resource_group.this.id), 0, 8)}")
  image_repository        = "azure-cloud-cost-connector"
  image_uri               = "${azurerm_container_registry.collector.login_server}/${local.image_repository}:${var.artifact_version}"
  workload_profile_name   = "Consumption"
  memory                  = format("%gGi", var.cpu * 2)
  mit_api_key_secret_name = "mit-api-key"

  runtime_environment = {
    AZURE_BILLING_ACCOUNT_ID = var.billing_account_id
    AZURE_CLIENT_ID          = data.azurerm_user_assigned_identity.runtime.client_id
    CONNECTOR_VERSION        = var.artifact_version
    ENVIRONMENT_NAME         = var.environment_name
    TIMEZONE                 = "UTC"
    EMPIRIK_API_URL          = var.empirik_api_url
    ORG_KEY                  = var.org_key
    COST_SOURCE_ID           = tostring(var.cost_source_id)
    SUBSCRIPTION_ALLOWLIST   = join(",", var.subscription_allowlist)
    SUBSCRIPTION_DENYLIST    = join(",", var.subscription_denylist)
    EVALUATION_LAG_DAYS      = tostring(var.evaluation_lag_days)
    ANOMALY_THRESHOLD_PCT    = tostring(var.anomaly_threshold_pct)
    MIN_ABSOLUTE_DELTA_USD   = tostring(var.min_absolute_delta_usd)
    MIN_BASELINE_USD         = tostring(var.min_baseline_usd)
  }

  daily_environment = merge(local.runtime_environment, {
    COLLECTOR_JOB_ROLE        = "daily"
    RUN_SOFT_DEADLINE_SECONDS = tostring(var.timeout_seconds - 300)
  })
  backfill_environment = merge(local.runtime_environment, {
    COLLECTOR_JOB_ROLE        = "backfill"
    RUN_SOFT_DEADLINE_SECONDS = tostring(var.backfill_timeout_seconds - 300)
  })

  # The range lives in the saved job template, so every backfill execution is an
  # empty-body start that replays exactly these arguments.
  backfill_args = concat(
    ["--mode=backfill"],
    var.backfill_start_date == "" ? ["--days=${var.backfill_days}"] : ["--start-date=${var.backfill_start_date}", "--end-date=${var.backfill_end_date}"],
  )

  # Last date the backfill may cover: the daily evaluation date (N-2 by default)
  # at plan time, in UTC.
  latest_backfill_date = formatdate("YYYY-MM-DD", timeadd(plantimestamp(), "-${var.evaluation_lag_days * 24}h"))

  default_tags = merge({
    application = "emp-cloud-cost"
    managed_by  = "terraform"
    provider    = "azure"
  }, var.tags)
}

resource "azurerm_log_analytics_workspace" "collector" {
  name                = local.workspace_name
  location            = local.location
  resource_group_name = data.azurerm_resource_group.this.name
  sku                 = "PerGB2018"
  retention_in_days   = var.log_retention_days
  tags                = local.default_tags
}

resource "azurerm_container_registry" "collector" {
  name                          = local.registry_name
  location                      = local.location
  resource_group_name           = data.azurerm_resource_group.this.name
  sku                           = "Basic"
  admin_enabled                 = false
  anonymous_pull_enabled        = false
  public_network_access_enabled = true
  tags                          = local.default_tags
}

resource "azurerm_role_assignment" "acr_pull" {
  scope                            = azurerm_container_registry.collector.id
  role_definition_name             = "AcrPull"
  principal_id                     = data.azurerm_user_assigned_identity.runtime.principal_id
  principal_type                   = "ServicePrincipal"
  skip_service_principal_aad_check = true
}

# Azure RBAC assignments can take a minute to reach the registry data plane.
resource "time_sleep" "acr_pull_propagation" {
  create_duration = "${var.role_propagation_seconds}s"

  triggers = {
    role_assignment_id = azurerm_role_assignment.acr_pull.id
  }
}

resource "terraform_data" "collector_image" {
  triggers_replace = [
    var.artifact_version,
    var.jfrog_artifactory_url,
    var.jfrog_repository,
    local.image_uri,
  ]

  provisioner "local-exec" {
    command = "${path.module}/scripts/import-jfrog-image.sh"
    environment = {
      JFROG_ARTIFACTORY_URL = var.jfrog_artifactory_url
      JFROG_REPOSITORY      = var.jfrog_repository
      ARTIFACT_VERSION      = var.artifact_version
      REGISTRY_ID           = azurerm_container_registry.collector.id
      TARGET_IMAGE          = local.image_uri
    }
  }
}

resource "azurerm_container_app_environment" "collector" {
  name                       = local.environment_name
  location                   = local.location
  resource_group_name        = data.azurerm_resource_group.this.name
  logs_destination           = "log-analytics"
  log_analytics_workspace_id = azurerm_log_analytics_workspace.collector.id
  tags                       = local.default_tags

  workload_profile {
    name                  = local.workload_profile_name
    workload_profile_type = "Consumption"
  }
}

resource "azurerm_container_app_job" "daily" {
  name                         = local.daily_job_name
  location                     = local.location
  resource_group_name          = data.azurerm_resource_group.this.name
  container_app_environment_id = azurerm_container_app_environment.collector.id
  workload_profile_name        = local.workload_profile_name
  replica_timeout_in_seconds   = var.timeout_seconds
  replica_retry_limit          = var.max_retries
  tags                         = local.default_tags

  schedule_trigger_config {
    cron_expression          = var.schedule_expression
    parallelism              = 1
    replica_completion_count = 1
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [var.managed_identity_id]
  }

  registry {
    server   = azurerm_container_registry.collector.login_server
    identity = var.managed_identity_id
  }

  secret {
    name  = local.mit_api_key_secret_name
    value = var.mit_api_key
  }

  template {
    container {
      name   = "collector"
      image  = local.image_uri
      cpu    = var.cpu
      memory = local.memory
      # The image has only an ENTRYPOINT; args replace its (empty) CMD.
      args = ["--mode=daily"]

      dynamic "env" {
        for_each = local.daily_environment
        content {
          name  = env.key
          value = env.value
        }
      }

      env {
        name        = "MIT_API_KEY"
        secret_name = local.mit_api_key_secret_name
      }
    }
  }

  depends_on = [
    terraform_data.collector_image,
    time_sleep.acr_pull_propagation,
  ]
}

resource "azurerm_container_app_job" "backfill" {
  name                         = local.backfill_job_name
  location                     = local.location
  resource_group_name          = data.azurerm_resource_group.this.name
  container_app_environment_id = azurerm_container_app_environment.collector.id
  workload_profile_name        = local.workload_profile_name
  replica_timeout_in_seconds   = var.backfill_timeout_seconds
  # An automatic retry would replay the whole range from the start.
  replica_retry_limit = 0
  tags                = local.default_tags

  manual_trigger_config {
    parallelism              = 1
    replica_completion_count = 1
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [var.managed_identity_id]
  }

  registry {
    server   = azurerm_container_registry.collector.login_server
    identity = var.managed_identity_id
  }

  secret {
    name  = local.mit_api_key_secret_name
    value = var.mit_api_key
  }

  template {
    container {
      name   = "collector"
      image  = local.image_uri
      cpu    = var.cpu
      memory = local.memory
      args   = local.backfill_args

      dynamic "env" {
        for_each = local.backfill_environment
        content {
          name  = env.key
          value = env.value
        }
      }

      env {
        name        = "MIT_API_KEY"
        secret_name = local.mit_api_key_secret_name
      }
    }
  }

  lifecycle {
    precondition {
      condition     = (var.backfill_start_date == "") == (var.backfill_end_date == "")
      error_message = "Supply both backfill_start_date and backfill_end_date, or omit both to backfill backfill_days dates ending at N-2."
    }

    precondition {
      condition     = var.backfill_start_date == "" || try(timecmp(format("%sT00:00:00Z", var.backfill_start_date), format("%sT00:00:00Z", var.backfill_end_date)) <= 0, false)
      error_message = "backfill_start_date must be on or before backfill_end_date."
    }

    precondition {
      condition     = var.backfill_start_date == "" || try(timecmp(timeadd(format("%sT00:00:00Z", var.backfill_start_date), "4392h"), format("%sT00:00:00Z", var.backfill_end_date)) >= 0, false)
      error_message = "A backfill range must span at most 184 dates."
    }
  }

  depends_on = [
    terraform_data.collector_image,
    time_sleep.acr_pull_propagation,
  ]
}

# Records what the backfill covers. Replacing it (first deployment, a new range,
# or a new backfill_run_id) starts the backfill job once. Connector upgrades do
# not change it, so they never replay a backfill.
resource "terraform_data" "backfill_trigger" {
  count = var.backfill_enabled ? 1 : 0

  triggers_replace = {
    args   = join(" ", local.backfill_args)
    run_id = var.backfill_run_id
  }
  input = local.backfill_args

  lifecycle {
    precondition {
      condition     = var.backfill_end_date == "" || try(timecmp(format("%sT00:00:00Z", var.backfill_end_date), format("%sT00:00:00Z", local.latest_backfill_date)) <= 0, false)
      error_message = "backfill_end_date must be on or before the daily evaluation date (today minus evaluation_lag_days, UTC)."
    }
  }
}

# Empty-body start: the execution runs the saved backfill template exactly.
# Terraform does not wait for the execution; follow it in Log Analytics.
resource "azapi_resource_action" "backfill_start" {
  count = var.backfill_enabled ? 1 : 0

  type                   = "Microsoft.App/jobs@2024-03-01"
  resource_id            = azurerm_container_app_job.backfill.id
  action                 = "start"
  method                 = "POST"
  response_export_values = ["name"]

  lifecycle {
    replace_triggered_by = [terraform_data.backfill_trigger[count.index]]
  }

  depends_on = [terraform_data.backfill_trigger]
}
