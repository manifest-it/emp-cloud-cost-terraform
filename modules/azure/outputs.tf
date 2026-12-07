output "daily_job_name" {
  description = "Name of the scheduled daily Container Apps Job."
  value       = azurerm_container_app_job.daily.name
}

output "backfill_job_name" {
  description = "Name of the manually triggered backfill Container Apps Job."
  value       = azurerm_container_app_job.backfill.name
}

output "backfill_args" {
  description = "Arguments saved in the backfill job template."
  value       = local.backfill_args
}

output "backfill_execution_name" {
  description = "Execution started by the last apply that triggered a backfill, or null when backfill_enabled is false."
  value       = try(azapi_resource_action.backfill_start[0].output.name, null)
}

output "backfill_start_command" {
  description = "Re-runs the saved backfill, for example after fixing the billing role or to resume from a later start date set in Terraform."
  value       = "az containerapp job start --name ${azurerm_container_app_job.backfill.name} --resource-group ${data.azurerm_resource_group.this.name}"
}

output "container_app_environment_id" {
  description = "Container Apps environment that hosts both jobs."
  value       = azurerm_container_app_environment.collector.id
}

output "container_registry_login_server" {
  description = "Vendor-owned Azure Container Registry containing the collector image."
  value       = azurerm_container_registry.collector.login_server
}

output "collector_image_uri" {
  description = "Exact immutable image tag deployed to both jobs."
  value       = local.image_uri
}

output "managed_identity_client_id" {
  description = "Client ID of the pre-created managed identity used by both jobs."
  value       = data.azurerm_user_assigned_identity.runtime.client_id
}

output "managed_identity_principal_id" {
  description = "Principal ID that must hold the billing role on the billing account."
  value       = data.azurerm_user_assigned_identity.runtime.principal_id
}

output "log_analytics_workspace_id" {
  description = "Log Analytics workspace receiving collector logs."
  value       = azurerm_log_analytics_workspace.collector.id
}

output "log_query" {
  description = "Log Analytics (KQL) query for collector executions."
  value       = "ContainerAppConsoleLogs_CL | where ContainerJobName_s in (\"${azurerm_container_app_job.daily.name}\", \"${azurerm_container_app_job.backfill.name}\") | project TimeGenerated, ContainerJobName_s, ContainerGroupName_s, Log_s | order by TimeGenerated desc"
}

output "connector_version" {
  description = "Exact immutable connector version deployed to Azure."
  value       = var.artifact_version
}

output "location" {
  description = "Azure region containing the connector resources."
  value       = local.location
}
