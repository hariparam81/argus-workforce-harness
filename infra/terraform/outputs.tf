output "project_id" {
  value = data.google_project.selected.project_id
}

output "project_number" {
  value = data.google_project.selected.number
}

output "firestore_database_id" {
  value = var.provision_firestore ? google_firestore_database.workforce[0].name : null
}

output "authorization_database_id" {
  value = var.provision_firestore ? google_firestore_database.authorization[0].name : null
}

output "runtime_service_account" {
  value = var.deploy_runtime ? google_service_account.runtime[0].email : null
}

output "authorization_writer_service_account" {
  value = var.provision_firestore ? google_service_account.authorization_writer[0].email : null
}

output "cloud_run_uri" {
  value = var.deploy_runtime ? google_cloud_run_v2_service.api[0].uri : null
}
