variable "resource_group_name" {
  description = "Existing resource group that contains the pre-created managed identity and receives the connector resources."
  type        = string

  validation {
    condition     = can(regex("^[-\\w._()]{1,90}$", var.resource_group_name)) && !endswith(var.resource_group_name, ".")
    error_message = "resource_group_name must be a valid Azure resource group name."
  }
}

variable "location" {
  description = "Azure region for the connector resources. Null uses the resource group's location."
  type        = string
  default     = null
  nullable    = true
}

variable "managed_identity_id" {
  description = "Resource ID of the user-assigned managed identity created before apply. A billing administrator must already have granted it the billing role on billing_account_id. The module never creates or deletes it."
  type        = string

  validation {
    condition     = can(regex("(?i)^/subscriptions/[0-9a-f-]{36}/resourceGroups/[^/]+/providers/Microsoft\\.ManagedIdentity/userAssignedIdentities/[^/]+$", var.managed_identity_id))
    error_message = "managed_identity_id must be the resource ID of a user-assigned managed identity."
  }
}

variable "billing_account_id" {
  description = "EA enrollment number (digits) or MCA billing account ID (<guid>:<guid>_YYYY-MM-DD) queried at billing-account scope."
  type        = string

  validation {
    condition     = can(regex("^[0-9]+$", var.billing_account_id)) || can(regex("^[0-9a-fA-F-]{36}:[0-9a-fA-F-]{36}_[0-9]{4}-[0-9]{2}-[0-9]{2}$", var.billing_account_id))
    error_message = "billing_account_id must be an EA enrollment number or an MCA billing account ID."
  }
}

variable "artifact_version" {
  description = "Exact immutable Azure collector semantic version, without the azure-connector-v prefix."
  type        = string

  validation {
    condition     = can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+([+-][0-9A-Za-z.-]+)?$", var.artifact_version))
    error_message = "artifact_version must be an exact semantic version without a v prefix."
  }
}

variable "jfrog_artifactory_url" {
  description = "HTTPS JFrog Artifactory base URL ending in /artifactory."
  type        = string

  validation {
    condition     = can(regex("^https://[^/@]+(?:\\.[^/@]+)+/artifactory$", var.jfrog_artifactory_url)) && !strcontains(trimprefix(var.jfrog_artifactory_url, "https://"), "@")
    error_message = "jfrog_artifactory_url must be a credential-free HTTPS URL ending in /artifactory."
  }
}

variable "jfrog_repository" {
  description = "JFrog generic repository containing immutable connector releases."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9._-]+$", var.jfrog_repository))
    error_message = "jfrog_repository may contain only letters, digits, dots, underscores, and hyphens."
  }
}

variable "empirik_api_url" {
  description = "Full HTTPS MIT cost-ingestion endpoint issued by Manifest."
  type        = string

  validation {
    condition     = can(regex("^https://([A-Za-z0-9-]+\\.)*(manifestit\\.io|manifestit\\.tech|empirik\\.io|empirik\\.tech)(:[0-9]+)?/client/cost/?$", var.empirik_api_url)) && !strcontains(trimprefix(var.empirik_api_url, "https://"), "@")
    error_message = "empirik_api_url must be the HTTPS /client/cost endpoint on an approved Manifest or Empirik domain."
  }
}

variable "org_key" {
  description = "EMP organization key sent with each ingestion request."
  type        = string

  validation {
    condition     = length(trimspace(var.org_key)) > 0
    error_message = "org_key must not be empty."
  }
}

variable "cost_source_id" {
  description = "Cost Source Configuration ID returned by Cost Source Create or Update."
  type        = number

  validation {
    condition     = var.cost_source_id > 0 && floor(var.cost_source_id) == var.cost_source_id
    error_message = "cost_source_id must be a positive integer."
  }
}

variable "mit_api_key" {
  description = "MIT API key supplied by the onboarding application. Stored as a Container Apps job secret and in Terraform state."
  type        = string
  sensitive   = true

  validation {
    condition     = length(trimspace(var.mit_api_key)) > 0
    error_message = "mit_api_key must not be empty."
  }
}

variable "environment_name" {
  description = "Non-secret environment label added to emitted metrics."
  type        = string

  validation {
    condition     = length(trimspace(var.environment_name)) > 0
    error_message = "environment_name must not be empty."
  }
}

variable "resource_prefix" {
  description = "Prefix used for connector resources. Jobs are named <prefix>-agent and <prefix>-backfill (Container Apps job names are limited to 32 characters)."
  type        = string
  default     = "emp-azure-cloud-cost"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,22}$", var.resource_prefix)) && !endswith(var.resource_prefix, "-") && !strcontains(var.resource_prefix, "--")
    error_message = "resource_prefix must be 3-23 lowercase letters, digits, or single hyphens, start with a letter, and not end in a hyphen."
  }
}

variable "container_registry_name" {
  description = "Globally unique name of the vendor-owned Azure Container Registry. Null derives a stable name from resource_prefix and the resource group."
  type        = string
  default     = null
  nullable    = true

  validation {
    condition     = var.container_registry_name == null || can(regex("^[a-zA-Z0-9]{5,50}$", var.container_registry_name))
    error_message = "container_registry_name must be 5-50 letters or digits."
  }
}

variable "log_retention_days" {
  description = "Retention of the Log Analytics workspace that receives collector logs."
  type        = number
  default     = 30

  validation {
    condition     = var.log_retention_days >= 30 && var.log_retention_days <= 730 && floor(var.log_retention_days) == var.log_retention_days
    error_message = "log_retention_days must be an integer from 30 through 730."
  }
}

variable "evaluation_lag_days" {
  description = "Completed UTC calendar days to wait before evaluating billing data."
  type        = number
  default     = 2

  validation {
    condition     = var.evaluation_lag_days >= 1 && floor(var.evaluation_lag_days) == var.evaluation_lag_days
    error_message = "evaluation_lag_days must be an integer of at least 1."
  }
}

variable "anomaly_threshold_pct" {
  description = "Percentage increase over baseline required for an anomaly."
  type        = number
  default     = 10

  validation {
    condition     = var.anomaly_threshold_pct > 0
    error_message = "anomaly_threshold_pct must be greater than 0."
  }
}

variable "min_absolute_delta_usd" {
  description = "Minimum absolute USD increase required for an anomaly, compared on cent-rounded values."
  type        = number
  default     = 1

  validation {
    condition     = var.min_absolute_delta_usd >= 0
    error_message = "min_absolute_delta_usd must not be negative."
  }
}

variable "min_baseline_usd" {
  description = "Minimum baseline USD value required for anomaly evaluation."
  type        = number
  default     = 0.5

  validation {
    condition     = var.min_baseline_usd > 0
    error_message = "min_baseline_usd must be greater than 0."
  }
}

variable "subscription_allowlist" {
  description = "Optional subscription IDs to include. Empty includes all subscriptions. Add \"others\" to include charges without a subscription."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for id in var.subscription_allowlist : can(regex("^([0-9a-fA-F-]{36}|others)$", id))])
    error_message = "subscription_allowlist entries must be subscription GUIDs or \"others\"."
  }
}

variable "subscription_denylist" {
  description = "Optional subscription IDs to exclude. \"others\" excludes charges without a subscription."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for id in var.subscription_denylist : can(regex("^([0-9a-fA-F-]{36}|others)$", id))])
    error_message = "subscription_denylist entries must be subscription GUIDs or \"others\"."
  }
}

variable "schedule_expression" {
  description = "Cron expression of the daily job. Container Apps evaluates it in UTC."
  type        = string
  default     = "0 10 * * *"

  validation {
    condition     = length(split(" ", trimspace(var.schedule_expression))) == 5
    error_message = "schedule_expression must be a five-field cron expression."
  }
}

variable "timeout_seconds" {
  description = "Replica timeout of the daily job. The collector stops cleanly 300 seconds earlier."
  type        = number
  default     = 1800

  validation {
    condition     = var.timeout_seconds >= 600 && var.timeout_seconds <= 86400 && floor(var.timeout_seconds) == var.timeout_seconds
    error_message = "timeout_seconds must be an integer from 600 through 86400."
  }
}

variable "max_retries" {
  description = "Replica retries of the daily job after a failed execution."
  type        = number
  default     = 1

  validation {
    condition     = var.max_retries >= 0 && var.max_retries <= 10 && floor(var.max_retries) == var.max_retries
    error_message = "max_retries must be an integer from 0 through 10."
  }
}

variable "cpu" {
  description = "vCPU of each job replica. Memory is set to twice this value in Gi, as the Consumption profile requires."
  type        = number
  default     = 0.5

  validation {
    condition     = contains([0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2], var.cpu)
    error_message = "cpu must be one of 0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, or 2."
  }
}

variable "backfill_enabled" {
  description = "Create the backfill job and start it during terraform apply. It starts again only when the backfill range or backfill_run_id changes, never on a connector upgrade."
  type        = bool
  default     = false
  nullable    = false
}

variable "backfill_start_date" {
  description = "Optional first usage date (YYYY-MM-DD) of an explicit backfill range. Supply with backfill_end_date, or omit both to backfill backfill_days dates ending at N-2."
  type        = string
  default     = ""
  nullable    = false

  validation {
    condition     = var.backfill_start_date == "" || (can(regex("^[0-9]{4}-[0-9]{2}-[0-9]{2}$", var.backfill_start_date)) && can(formatdate("YYYY-MM-DD", format("%sT00:00:00Z", var.backfill_start_date))))
    error_message = "backfill_start_date must be empty or a valid YYYY-MM-DD date."
  }
}

variable "backfill_end_date" {
  description = "Optional last usage date (YYYY-MM-DD) of an explicit backfill range of at most 184 dates, on or before N-2."
  type        = string
  default     = ""
  nullable    = false

  validation {
    condition     = var.backfill_end_date == "" || (can(regex("^[0-9]{4}-[0-9]{2}-[0-9]{2}$", var.backfill_end_date)) && can(formatdate("YYYY-MM-DD", format("%sT00:00:00Z", var.backfill_end_date))))
    error_message = "backfill_end_date must be empty or a valid YYYY-MM-DD date."
  }
}

variable "backfill_days" {
  description = "Inclusive dates ending at N-2 to backfill when no explicit dates are supplied."
  type        = number
  default     = 15
  nullable    = false

  validation {
    condition     = var.backfill_days >= 1 && var.backfill_days <= 184 && floor(var.backfill_days) == var.backfill_days
    error_message = "backfill_days must be an integer from 1 through 184."
  }
}

variable "backfill_run_id" {
  description = "Free-form value; changing it starts the saved backfill again on the next apply, for example after fixing a missing billing role."
  type        = string
  default     = ""
  nullable    = false
}

variable "backfill_timeout_seconds" {
  description = "Replica timeout of the backfill job. The collector stops cleanly 300 seconds earlier and logs resume_from."
  type        = number
  default     = 7200
  nullable    = false

  validation {
    condition     = var.backfill_timeout_seconds >= 600 && var.backfill_timeout_seconds <= 86400 && floor(var.backfill_timeout_seconds) == var.backfill_timeout_seconds
    error_message = "backfill_timeout_seconds must be an integer from 600 through 86400."
  }
}

variable "role_propagation_seconds" {
  description = "Wait after granting AcrPull to the managed identity before the jobs can pull the image."
  type        = number
  default     = 60

  validation {
    condition     = var.role_propagation_seconds >= 0 && var.role_propagation_seconds <= 600 && floor(var.role_propagation_seconds) == var.role_propagation_seconds
    error_message = "role_propagation_seconds must be an integer from 0 through 600."
  }
}

variable "tags" {
  description = "Tags applied to connector resources."
  type        = map(string)
  default     = {}
}
