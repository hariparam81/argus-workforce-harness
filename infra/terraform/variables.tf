variable "project_id" {
  description = "Existing Argus GCP project. Never point this module at another project."
  type        = string
  default     = "argus-517221"

  validation {
    condition     = var.project_id == "argus-517221"
    error_message = "Workforce V1 is approved only in the existing argus-517221 project."
  }
}

variable "expected_project_number" {
  description = "Expected project number used as a fail-closed identity check."
  type        = string
  default     = "923916837073"
}

variable "region" {
  description = "Cloud Run and Artifact Registry region, selected after Atlas confirms locality and existing resources."
  type        = string
  default     = null
  nullable    = true
}

variable "firestore_location" {
  description = "Firestore location, selected only after Atlas inventories existing databases and residency requirements."
  type        = string
  default     = null
  nullable    = true
}

variable "firestore_database_id" {
  description = "Dedicated Native Firestore database ID. No existing database is converted or reused implicitly."
  type        = string
  default     = "argus-workforce-v1"
}

variable "enable_apis" {
  description = "Enable the listed runtime APIs. False by default pending approved change window."
  type        = bool
  default     = false
}

variable "provision_firestore" {
  description = "Create the dedicated Native Firestore database. False until G2/G3 prerequisites and location review are recorded."
  type        = bool
  default     = false
}

variable "deploy_runtime" {
  description = "Create the private Cloud Run service and scoped runtime identity. False until G2/G3 prerequisites are recorded."
  type        = bool
  default     = false
}

variable "container_image" {
  description = "Immutable Artifact Registry image reference for the reviewed harness build."
  type        = string
  default     = null
  nullable    = true
}

variable "allowed_project_uuid" {
  description = "Linear project UUID allowlist for Workforce V1 only. Must be checked against the approved project record."
  type        = string
  default     = null
  nullable    = true
}

variable "oidc_audience" {
  description = "Audience accepted by the API. Set to the canonical Cloud Run URL after service creation."
  type        = string
  default     = null
  nullable    = true
}

variable "linear_team_uuid" {
  description = "Argus Linear team UUID used by the read-only eligibility adapter."
  type        = string
  default     = null
  nullable    = true
}

variable "linear_secret_id" {
  description = "Existing Janus Linear secret ID only. No other executor secret is granted to the runtime."
  type        = string
  default     = null
  nullable    = true
}

variable "scheduler_job_enabled" {
  description = "Create a disabled Cloud Scheduler job only after manual V1 qualification. Creation may incur recurring charges."
  type        = bool
  default     = false
}

variable "scheduler_schedule" {
  description = "Reviewed cron expression for the disabled job. Do not set until pickup contract is approved."
  type        = string
  default     = null
  nullable    = true
}

variable "scheduler_body_base64" {
  description = "Base64 JSON body for one explicitly authorized V1 assignment. Never use a queue-wide or other-project query."
  type        = string
  default     = null
  nullable    = true
}

variable "create_budget" {
  description = "Create the approved USD 20 project budget with 50%, 80% and 100% alerts. Budget alerts are not a hard cap."
  type        = bool
  default     = false
}

variable "billing_account_id" {
  description = "Billing account ID from the verified project inventory, required only when creating the budget."
  type        = string
  default     = null
  nullable    = true
}

variable "gate_record_refs" {
  description = "Existing decision-register references for approved G1, G2 and G3, required before resource creation."
  type        = object({
    g1 = optional(string)
    g2 = optional(string)
    g3 = optional(string)
  })
  default = {}
}

variable "runtime_design_review_ref" {
  description = "Independent review reference confirming the runtime can read authorization policy without being able to write it."
  type        = string
  default     = null
  nullable    = true
}

variable "authorization_adapter_ready" {
  description = "Set true only after the immutable image uses distinct state and authorization databases and independent review records it."
  type        = bool
  default     = false
}

variable "linear_secret_scope_review_ref" {
  description = "Evidence that the selected Linear credential is read-only and scoped to the approved V1 project."
  type        = string
  default     = null
  nullable    = true
}

variable "linear_secret_version" {
  description = "Pinned numeric Secret Manager version for the reviewed read-only credential. Never use latest."
  type        = string
  default     = null
  nullable    = true
}
