locals {
  project_number_matches = data.google_project.selected.number == var.expected_project_number
  gated_change_requested = var.enable_apis || var.provision_firestore || var.deploy_runtime || var.scheduler_job_enabled || var.create_budget
  approvals_present      = try(length(trimspace(var.gate_record_refs.g1)) > 0 && length(trimspace(var.gate_record_refs.g2)) > 0 && length(trimspace(var.gate_record_refs.g3)) > 0, false)
  required_apis = toset(concat([
    "artifactregistry.googleapis.com",
    "billingbudgets.googleapis.com",
    "firestore.googleapis.com",
    "iam.googleapis.com",
    "iamcredentials.googleapis.com",
    "logging.googleapis.com",
    "run.googleapis.com",
    "secretmanager.googleapis.com",
    "serviceusage.googleapis.com",
    "sts.googleapis.com",
  ], var.scheduler_job_enabled ? ["cloudscheduler.googleapis.com"] : []))
}

resource "terraform_data" "guardrails" {
  input = {
    project_id     = var.project_id
    project_number = data.google_project.selected.number
  }

  lifecycle {
    precondition {
      condition     = local.project_number_matches
      error_message = "The selected project number does not match the approved Argus project."
    }

    precondition {
      condition     = !local.gated_change_requested || local.approvals_present
      error_message = "Resource changes require recorded G1, G2 and G3 decision references. Do not use placeholder references."
    }

    precondition {
      condition     = !var.provision_firestore || (var.firestore_location != null && trimspace(var.firestore_location) != "")
      error_message = "Firestore location must come from Atlas inventory and residency review."
    }

    precondition {
      condition     = !var.provision_firestore || var.enable_apis
      error_message = "Firestore creation requires the approved API enablement set."
    }

    precondition {
      condition     = !var.create_budget || var.enable_apis
      error_message = "Budget creation requires the approved API enablement set."
    }

    precondition {
      condition     = !var.deploy_runtime || (var.enable_apis && var.provision_firestore && var.authorization_adapter_ready && var.region != null && trimspace(var.region) != "" && var.container_image != null && can(regex("@sha256:[a-f0-9]{64}$", var.container_image)) && var.allowed_project_uuid != null && var.oidc_audience != null && var.linear_team_uuid != null && var.linear_secret_id != null && var.linear_secret_version != null && can(regex("^[1-9][0-9]*$", var.linear_secret_version)) && var.runtime_design_review_ref != null && trimspace(var.runtime_design_review_ref) != "" && var.linear_secret_scope_review_ref != null && trimspace(var.linear_secret_scope_review_ref) != "")
      error_message = "Runtime deployment requires enabled APIs, both scoped databases, an updated authorization adapter, reviewed region, immutable image digest, V1 project UUID, OIDC audience, a verified read-only Linear credential and independent reviews of the runtime boundary and credential scope."
    }

    precondition {
      condition     = !var.scheduler_job_enabled || (var.enable_apis && var.deploy_runtime && var.scheduler_schedule != null && var.scheduler_body_base64 != null)
      error_message = "Scheduler creation requires enabled APIs, the private runtime, a reviewed schedule and a single-assignment payload."
    }

    precondition {
      condition     = !var.create_budget || (var.billing_account_id != null && can(regex("^[0-9A-Fa-f-]+$", var.billing_account_id)))
      error_message = "Budget creation requires the verified billing account ID."
    }
  }
}

resource "google_project_service" "runtime" {
  for_each = var.enable_apis ? local.required_apis : toset([])

  project            = var.project_id
  service            = each.value
  disable_on_destroy = false
  depends_on         = [terraform_data.guardrails]
}

resource "google_firestore_database" "workforce" {
  count = var.provision_firestore ? 1 : 0

  project                     = var.project_id
  name                        = var.firestore_database_id
  location_id                 = var.firestore_location
  type                        = "FIRESTORE_NATIVE"
  delete_protection_state     = "DELETE_PROTECTION_ENABLED"
  point_in_time_recovery_enablement = "POINT_IN_TIME_RECOVERY_ENABLED"
  depends_on                  = [google_project_service.runtime, terraform_data.guardrails]
}

resource "google_firestore_database" "authorization" {
  count = var.provision_firestore ? 1 : 0

  project                     = var.project_id
  name                        = "argus-workforce-v1-authz"
  location_id                 = var.firestore_location
  type                        = "FIRESTORE_NATIVE"
  delete_protection_state     = "DELETE_PROTECTION_ENABLED"
  point_in_time_recovery_enablement = "POINT_IN_TIME_RECOVERY_ENABLED"
  depends_on                  = [google_project_service.runtime, terraform_data.guardrails]
}

resource "google_artifact_registry_repository" "workforce" {
  count = var.deploy_runtime ? 1 : 0

  project       = var.project_id
  location      = var.region
  repository_id = "argus-workforce-v1"
  description   = "Private Workforce V1 harness images"
  format        = "DOCKER"

  depends_on = [google_project_service.runtime, terraform_data.guardrails]
}

resource "google_service_account" "runtime" {
  count = var.deploy_runtime ? 1 : 0

  project      = var.project_id
  account_id   = "argus-wfv1-runtime"
  display_name = "Argus Workforce V1 runtime"
  description  = "Dedicated private API runtime identity. No executor or deploy permissions."
}

resource "google_firestore_database_iam_member" "runtime_state" {
  count = var.deploy_runtime && var.provision_firestore ? 1 : 0

  project    = var.project_id
  database   = google_firestore_database.workforce[0].name
  role       = "roles/datastore.user"
  member     = "serviceAccount:${google_service_account.runtime[0].email}"
  depends_on = [terraform_data.guardrails]
}

resource "google_firestore_database_iam_member" "runtime_policy_reader" {
  count = var.deploy_runtime && var.provision_firestore ? 1 : 0

  project    = var.project_id
  database   = google_firestore_database.authorization[0].name
  role       = "roles/datastore.viewer"
  member     = "serviceAccount:${google_service_account.runtime[0].email}"
  depends_on = [terraform_data.guardrails]
}

resource "google_service_account" "authorization_writer" {
  count = var.provision_firestore ? 1 : 0

  project      = var.project_id
  account_id   = "argus-wfv1-authz-writer"
  display_name = "Argus Workforce V1 authorization writer"
  description  = "Separate control-plane identity. It is not attached to the execution API or any executor."
}

resource "google_firestore_database_iam_member" "authorization_writer" {
  count = var.provision_firestore ? 1 : 0

  project    = var.project_id
  database   = google_firestore_database.authorization[0].name
  role       = "roles/datastore.user"
  member     = "serviceAccount:${google_service_account.authorization_writer[0].email}"
  depends_on = [terraform_data.guardrails]
}

resource "google_secret_manager_secret_iam_member" "linear" {
  count = var.deploy_runtime ? 1 : 0

  project   = var.project_id
  secret_id = var.linear_secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.runtime[0].email}"
}

resource "google_cloud_run_v2_service" "api" {
  count = var.deploy_runtime ? 1 : 0

  project             = var.project_id
  name                = "argus-workforce-v1-api"
  location            = var.region
  ingress             = "INGRESS_TRAFFIC_INTERNAL_ONLY"
  deletion_protection = true

  template {
    service_account                  = google_service_account.runtime[0].email
    timeout                          = "300s"
    max_instance_request_concurrency = 1

    scaling {
      min_instance_count = 0
      max_instance_count = 1
    }

    containers {
      image = var.container_image

      resources {
        limits = {
          cpu    = "1"
          memory = "512Mi"
        }
      }

      env {
        name  = "GOOGLE_CLOUD_PROJECT"
        value = var.project_id
      }

      env {
        name  = "FIRESTORE_DATABASE"
        value = var.firestore_database_id
      }

      env {
        name  = "ALLOWED_PROJECT_UUID"
        value = var.allowed_project_uuid
      }

      env {
        name  = "OIDC_AUDIENCE"
        value = var.oidc_audience
      }

      env {
        name  = "LINEAR_TEAM_UUID"
        value = var.linear_team_uuid
      }

      env {
        name = "LINEAR_AUTHORIZATION"
        value_source {
          secret_key_ref {
            secret  = var.linear_secret_id
            version = var.linear_secret_version
          }
        }
      }
    }
  }

  depends_on = [
    google_firestore_database_iam_member.runtime_state,
    google_firestore_database_iam_member.runtime_policy_reader,
    google_secret_manager_secret_iam_member.linear,
    google_artifact_registry_repository.workforce,
    google_project_service.runtime,
    terraform_data.guardrails,
  ]
}

resource "google_service_account" "scheduler" {
  count = var.scheduler_job_enabled ? 1 : 0

  project      = var.project_id
  account_id   = "argus-wfv1-scheduler"
  display_name = "Argus Workforce V1 scheduler invoker"
  description  = "Can invoke only the private Workforce V1 API. No Firestore or issue-write access."
}

resource "google_cloud_run_v2_service_iam_member" "scheduler_invoker" {
  count = var.scheduler_job_enabled && var.deploy_runtime ? 1 : 0

  project  = var.project_id
  location = var.region
  name     = google_cloud_run_v2_service.api[0].name
  role     = "roles/run.invoker"
  member   = "serviceAccount:${google_service_account.scheduler[0].email}"
}

resource "google_cloud_scheduler_job" "pickup" {
  count = var.scheduler_job_enabled ? 1 : 0

  project          = var.project_id
  region           = var.region
  name             = "argus-workforce-v1-pickup"
  description      = "Disabled until a single Workforce V1 assignment is authorized and manually qualified."
  schedule         = var.scheduler_schedule
  time_zone        = "Etc/UTC"
  paused            = true
  attempt_deadline = "30s"

  http_target {
    http_method = "POST"
    uri         = "${google_cloud_run_v2_service.api[0].uri}/v1/claim_task"
    body        = var.scheduler_body_base64

    oidc_token {
      service_account_email = google_service_account.scheduler[0].email
      audience              = var.oidc_audience
    }
  }

  retry_config {
    retry_count = 0
  }

  depends_on = [google_cloud_run_v2_service_iam_member.scheduler_invoker, google_project_service.runtime, terraform_data.guardrails]
}

resource "google_billing_budget" "workforce" {
  count = var.create_budget ? 1 : 0

  billing_account = var.billing_account_id
  display_name    = "Argus Workforce V1 USD 20 limit"

  budget_filter {
    projects = ["projects/${data.google_project.selected.number}"]
  }

  amount {
    specified_amount {
      currency_code = "USD"
      units         = "20"
    }
  }

  threshold_rules {
    threshold_percent = 0.5
  }

  threshold_rules {
    threshold_percent = 0.8
  }

  threshold_rules {
    threshold_percent = 1.0
  }

  all_updates_rule {
    disable_default_iam_recipients = false
  }

  depends_on = [terraform_data.guardrails]
}
