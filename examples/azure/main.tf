terraform {
  required_version = ">= 1.6.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "= 4.81.0"
    }
    azapi = {
      source  = "Azure/azapi"
      version = "= 2.14.0"
    }
  }
}

provider "azurerm" {
  features {}
  subscription_id = var.subscription_id
}

provider "azapi" {
  subscription_id = var.subscription_id
}

variable "subscription_id" {
  description = "Deployment subscription that contains resource_group_name."
  type        = string
}
variable "resource_group_name" { type = string }
variable "managed_identity_id" { type = string }
variable "billing_account_id" { type = string }
variable "org_key" { type = string }
variable "cost_source_id" {
  description = "ID returned by Cost Source Configuration create or update."
  type        = number
}
variable "mit_api_key" {
  type      = string
  sensitive = true
}

variable "backfill_enabled" {
  type    = bool
  default = false
}

variable "backfill_start_date" {
  type    = string
  default = ""
}

variable "backfill_end_date" {
  type    = string
  default = ""
}

variable "backfill_run_id" {
  type    = string
  default = ""
}

module "manifest_cloud_cost_azure" {
  source = "../../modules/azure"

  resource_group_name = var.resource_group_name
  managed_identity_id = var.managed_identity_id
  billing_account_id  = var.billing_account_id

  artifact_version      = "0.1.0"
  jfrog_artifactory_url = "https://manifestit.jfrog.io/artifactory"
  jfrog_repository      = "mit-cloud-cost-agent"

  empirik_api_url  = "https://customer.api.manifestit.tech/client/cost"
  org_key          = var.org_key
  cost_source_id   = var.cost_source_id
  mit_api_key      = var.mit_api_key
  environment_name = "production"

  backfill_enabled    = var.backfill_enabled
  backfill_start_date = var.backfill_start_date
  backfill_end_date   = var.backfill_end_date
  backfill_run_id     = var.backfill_run_id
}

output "daily_job_name" {
  value = module.manifest_cloud_cost_azure.daily_job_name
}

output "backfill_job_name" {
  value = module.manifest_cloud_cost_azure.backfill_job_name
}

output "backfill_execution_name" {
  value = module.manifest_cloud_cost_azure.backfill_execution_name
}
