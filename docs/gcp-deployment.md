# Workforce V1 GCP deployment preparation

This directory prepares a least-privilege deployment for the existing Argus project `argus-517221` (`923916837073`). It does not provision resources by default. Every creation switch is false in the example variables.

## Current gate state

- GitHub OIDC federation was verified with the manually dispatched identity workflow.
- The WIF deploy service account has no project roles and no secret access.
- The repository's `main` branch and `workforce-v1` environment were previously found without required-review protection. Keep the deploy identity unprivileged until the GitHub protection path is resolved and verified.
- The Workforce PRD 0.2 remains a review candidate. G1/G2/G3 references are not recorded here.
- The current development API uses one Firestore client for authorization documents and execution state. That cannot enforce the PRD rule that only a trusted control plane may write authorizations. The IaC therefore separates state and authorization databases, grants the API read-only access to authorization policy, and requires an independent runtime-boundary review before Cloud Run can be enabled. The API must be updated to use both databases before runtime deployment.
- Existing Linear Secret Manager names do not establish that their tokens are read-only. The API must not receive a Linear token until the token's scopes and V1 project restriction are independently verified or a dedicated restricted credential is issued.
- ARG-22 explicitly prohibits provisioning from its current work package.
- Human-approved GCP region: `us-west1` (Oregon), recorded in DEC-TRANS-014. Use this for regional resources and Firestore unless a fresh inventory or residency requirement reveals a conflict.
- The completed operator inventory confirmed Firestore, Cloud Run, Artifact Registry, and Billing Budgets APIs are enabled. No Firestore databases, Cloud Run services, Artifact Registry repositories, or billing budgets were listed. Cloud Scheduler API is disabled. No matching project-level grants for the listed executor/deploy service accounts were returned; the deploy service account's workload identity binding is present. Current project spend remains unknown.
- `scripts/gcp-inventory.sh` now bounds each remote `gcloud` query to 15 seconds by default and continues after a timeout. Set `GCP_QUERY_TIMEOUT_SECONDS` to a positive integer to adjust it. A timed-out Scheduler query means its job inventory is unknown, not that there are no jobs.
- The $20 one-time Workforce V1 ceiling is approved through 2026-12-28 (DEC-TRANS-011/014). It is not recurring authorization. Exact Terraform resource count, current spend, pending costs, and forecast must be reviewed before apply.
- No runtime, database, budget alert, scheduler job, or new IAM grant has been created by this configuration.

## Cost controls

The Terraform budget resource is scoped to this project and sets USD 20 alerts at 50%, 80%, and 100%. Budget alerts notify; they do not cap spend. Cloud Run is configured for zero minimum and one maximum instance. Scheduler API and job creation stay disabled unless `scheduler_job_enabled = true`; when requested, the job is created paused with retries zero. The scheduler job and any post-launch recurring service require separate review against the actual cost report. No inference service or model key is included.

## Required inputs before a plan that changes cloud resources

1. Run `bash scripts/gcp-inventory.sh` from Cloud Shell with the active project set to `argus-517221`. It is read-only and prints no secret values. Atlas records project number, billing account, current project spend, API state, existing Firestore databases and locations, residency requirements, Cloud Run quotas, Artifact Registry regions, Secret Manager metadata, logging retention, and existing budgets. Actual and projected spend must be checked in Billing > Reports in the Cloud Console.
2. Minerva files a reviewed PRD baseline. Veritas records an independent specification review. Janus records coordination and dependency findings.
3. The Human records applicable G1, G2, and G3 decision references in the existing decision register. The approved one-time ceiling is USD 20; no recurring expenditure is implied.
4. Janus confirms the exact Workforce Linear project UUID and approved V1 issue/revision list. Existing Token Factory, cookbook, gateway, gallery, and release assignments are excluded.
5. Protect the production workflow with the available GitHub branch and environment controls. Verify allowed OIDC claims and denied fork, non-main branch, wrong workflow and wrong environment cases before granting deploy roles. Confirm that the human approval boundary cannot be bypassed by changing the workflow.
6. Atlas and Janus approve the runtime identity boundary and direct secret binding. The runtime API reads authorization records from a separate database and writes only execution state. A separate control-plane identity writes authorization records and is not attached to the API or to any executor. Other executor secrets are never granted to this service.
7. The reviewed image must be addressed by immutable sha256 digest. Cloud Run stays internal-only, without a public invoker. The dedicated runtime identity receives write access only on the dedicated Workforce state database, read-only access on the authorization database, and Secret Accessor only on the selected Janus secret.

## Operator flow after gates

1. Use the existing verified project and current billing account. Do not create a new project or repurpose an existing database.
2. Copy `terraform.tfvars.example` to an untracked `terraform.tfvars`. The approved region values are `us-west1`; confirm them against fresh database and residency inventory before apply. Keep `scheduler_job_enabled = false` for initial manual API qualification.
3. Set `gate_record_refs` to the real G1/G2/G3 decision IDs. Do not enter placeholders.
4. Review Terraform's proposed resources and IAM members with Atlas and Veritas. Stop if it grants access outside the dedicated database or selected secret, changes an existing service, enables public invocation, enables recurring pickup, or estimates costs that can exhaust the remaining USD 20 authorization.
5. Apply only after the Human's applicable gates are recorded. Capture the plan, apply result, service URL, database location, budget settings, IAM policy, and actual cost evidence in the approved Drive and Linear records.
6. Qualify an explicitly authorized V1 fixture manually. Keep Scheduler absent or paused and do not run against other projects. Enable a schedule only after independent validation and a separate review of its monthly cost and exact single-assignment payload.

The `terraform_data.guardrails` resource checks project number and requires non-empty G1/G2/G3 references for any cloud changes. Runtime deployment also requires explicit evidence that the dual-database authorization adapter is implemented, plus independent reviews of its trust boundary and the Linear credential's scope. This is an additional fail-closed check, not a replacement for Human approval or independent review. Terraform state must be stored in the approved private backend before use; no backend or state bucket is created here.
