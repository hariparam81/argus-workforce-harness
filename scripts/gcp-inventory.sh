#!/usr/bin/env bash
set -u

EXPECTED_PROJECT_ID="argus-517221"
EXPECTED_PROJECT_NUMBER="923916837073"

# gcloud can offer to enable a missing API while listing a resource. Disable
# interactive prompts so an inventory query can never change project state.
export CLOUDSDK_CORE_DISABLE_PROMPTS=1
GCP_QUERY_TIMEOUT_SECONDS="${GCP_QUERY_TIMEOUT_SECONDS:-15}"
if [[ ! "$GCP_QUERY_TIMEOUT_SECONDS" =~ ^[1-9][0-9]*$ ]]; then
  printf 'ERROR: GCP_QUERY_TIMEOUT_SECONDS must be a positive integer.\n' >&2
  exit 2
fi

run_command() {
  if command -v timeout >/dev/null 2>&1; then
    timeout --foreground --kill-after=5s "${GCP_QUERY_TIMEOUT_SECONDS}s" "$@"
  else
    "$@"
  fi
}

if ! command -v gcloud >/dev/null 2>&1; then
  printf 'ERROR: gcloud is not installed. Run this from the existing Google Cloud Shell.\n' >&2
  exit 127
fi

PROJECT_ID="$(gcloud config get-value project 2>/dev/null)"
if [[ "$PROJECT_ID" != "$EXPECTED_PROJECT_ID" ]]; then
  printf 'ERROR: active project is %s; expected %s. No queries run.\n' "$PROJECT_ID" "$EXPECTED_PROJECT_ID" >&2
  exit 2
fi

section() {
  printf '\n=== %s ===\n' "$1"
}

run_query() {
  local description="$1"
  shift
  printf '\n-- %s --\n' "$description"
  run_command "$@" || {
    local status=$?
    if [[ "$status" -eq 124 || "$status" -eq 137 ]]; then
      printf 'Query timed out after %s seconds; continuing.\n' "$GCP_QUERY_TIMEOUT_SECONDS"
    else
      printf 'Query unavailable (exit %s).\n' "$status"
    fi
  }
}

section "Project identity"
run_query "Project number, name and lifecycle state" \
  gcloud projects describe "$PROJECT_ID" --format='yaml(projectId,projectNumber,name,lifecycleState)'

section "Billing metadata"
run_query "Billing enabled and billing account ID; no spend data" \
  gcloud billing projects describe "$PROJECT_ID" --format='yaml(billingEnabled,billingAccountName)'

section "Enabled APIs"
API_QUERY_STATUS=0
ENABLED_APIS="$(run_command gcloud services list --enabled --project="$PROJECT_ID" --format='value(config.name)' 2>/dev/null)" || API_QUERY_STATUS=$?
if [[ -n "$ENABLED_APIS" ]]; then
  printf '%s\n' "$ENABLED_APIS"
  if [[ "$API_QUERY_STATUS" -eq 124 || "$API_QUERY_STATUS" -eq 137 ]]; then
    printf 'Enabled API inventory timed out after %s seconds; results may be partial.\n' "$GCP_QUERY_TIMEOUT_SECONDS"
  fi
elif [[ "$API_QUERY_STATUS" -eq 124 || "$API_QUERY_STATUS" -eq 137 ]]; then
  printf 'Enabled API inventory timed out after %s seconds.\n' "$GCP_QUERY_TIMEOUT_SECONDS"
else
  printf 'Enabled API inventory unavailable.\n'
fi

api_enabled() {
  grep -Fxq "$1" <<< "$ENABLED_APIS"
}

section "Firestore databases"
if api_enabled "firestore.googleapis.com"; then
  run_query "Database IDs, locations, type and deletion protection" \
    gcloud firestore databases list --project="$PROJECT_ID" --format='table(name,locationId,type,deleteProtectionState,pointInTimeRecoveryEnablement)'
else
  printf 'Firestore API is not enabled; skipped without enabling it.\n'
fi

section "Cloud Run services"
if api_enabled "run.googleapis.com"; then
  run_query "Service names and current URLs; no environment values" \
    gcloud run services list --platform=managed --project="$PROJECT_ID" --format='table(metadata.name,status.url)'
else
  printf 'Cloud Run API is not enabled; skipped without enabling it.\n'
fi

section "Cloud Scheduler jobs"
if api_enabled "cloudscheduler.googleapis.com"; then
  SCHEDULER_STATUS=0
  SCHEDULER_LOCATIONS="$(run_command gcloud scheduler locations list --project="$PROJECT_ID" --format='value(locationId)' 2>/dev/null)" || SCHEDULER_STATUS=$?
  if [[ "$SCHEDULER_STATUS" -eq 124 || "$SCHEDULER_STATUS" -eq 137 ]]; then
    printf 'Scheduler location lookup timed out after %s seconds; continuing with any locations returned.\n' "$GCP_QUERY_TIMEOUT_SECONDS"
  fi
  if [[ -n "$SCHEDULER_LOCATIONS" ]]; then
    while IFS= read -r LOCATION; do
      [[ -n "$LOCATION" ]] || continue
      run_query "Jobs in $LOCATION: names, schedules, paused state and retry count" \
        gcloud scheduler jobs list --location="$LOCATION" --project="$PROJECT_ID" \
        --format='table(name,schedule,state,retryConfig.retryCount)'
    done <<< "$SCHEDULER_LOCATIONS"
  else
    printf 'Scheduler locations unavailable.\n'
  fi
else
  printf 'Cloud Scheduler API is not enabled; skipped without enabling it.\n'
fi

section "Artifact Registry"
if api_enabled "artifactregistry.googleapis.com"; then
  run_query "Repository names, locations and formats" \
    gcloud artifacts repositories list --project="$PROJECT_ID" --format='table(name,format,mode)'
else
  printf 'Artifact Registry API is not enabled; skipped without enabling it.\n'
fi

section "Budget alerts"
BILLING_ACCOUNT="$(run_command gcloud billing projects describe "$PROJECT_ID" --format='value(billingAccountName)' 2>/dev/null || true)"
if [[ -n "$BILLING_ACCOUNT" ]] && api_enabled "billingbudgets.googleapis.com"; then
  BILLING_ACCOUNT_ID="${BILLING_ACCOUNT##*/}"
  run_query "Budgets on the linked billing account; inspect project filters in the output" \
    gcloud billing budgets list --billing-account="$BILLING_ACCOUNT_ID" --format='yaml(name,displayName,amount,budgetFilter,thresholdRules,allUpdatesRule)'
else
  printf '\nBilling account unavailable or Billing Budgets API disabled; budgets not queried.\n'
fi

section "Relevant project IAM grants"
if command -v jq >/dev/null 2>&1; then
  run_command gcloud projects get-iam-policy "$PROJECT_ID" --format=json 2>/dev/null | jq -r '
    .bindings[] as $binding
    | $binding.members[]
    | select(test("^serviceAccount:(sa-codex|sa-claude-work|sa-claude-code|sa-muse|argus-wfv1-deploy|argus-wfv1-runtime|argus-wfv1-authz-writer|argus-wfv1-scheduler)@argus-517221\\.iam\\.gserviceaccount\\.com$"))
    | "\($binding.role)\t\(.)"
  ' || printf 'Project IAM query unavailable.\n'
else
  printf 'jq unavailable; project IAM filter skipped.\n'
fi

section "Linear secret metadata and access policies"
for SECRET in linear-key-atlas linear-key-janus linear-key-mentor linear-key-mercury linear-key-minerva linear-key-saga linear-key-veritas linear-key-vulcan; do
  if run_command gcloud secrets describe "$SECRET" --project="$PROJECT_ID" --format='value(name)' >/dev/null 2>&1; then
    printf '\n-- %s --\n' "$SECRET"
    run_command gcloud secrets get-iam-policy "$SECRET" --project="$PROJECT_ID" --format='yaml(bindings)' || printf 'Secret IAM query unavailable.\n'
  else
    printf '\n-- %s --\nSecret not found or metadata access denied.\n' "$SECRET"
  fi
done

section "Workforce deploy identity federation binding"
run_query "Service-account IAM members only; no key or token material" \
  gcloud iam service-accounts get-iam-policy \
    "argus-wfv1-deploy@${PROJECT_ID}.iam.gserviceaccount.com" \
    --project="$PROJECT_ID" --format='yaml(bindings)'

printf '\nRead-only inventory complete. No resources, IAM policies, secrets, or billing settings were changed.\n'
printf 'Actual and projected spend must be checked in Billing > Reports in the Cloud Console.\n'
