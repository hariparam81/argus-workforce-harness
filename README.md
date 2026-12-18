# Workforce execution state API • ARG-26

Development build. No automatic pickup, Linear writes, secret access or provider calls. Do not expose this service to live tasks until the live Linear adapter qualification, spending controls and independent validation are complete.

## Test
Use Python 3.12 and Java 21. Install requirements.txt and pytest in a virtual environment. Start the Google Firestore emulator on 127.0.0.1 port 8787. Tested with emulator 1.19.8.

    FIRESTORE_EMULATOR_HOST=127.0.0.1:8787 python -m pytest -q

Tests use synthetic identities and fixtures in demo-workforce. They verify transaction behavior. They do not qualify Google authentication, real worker termination, external side effects or the launch gates.

## Service contract
The container requires GOOGLE_CLOUD_PROJECT, FIRESTORE_DATABASE, ALLOWED_PROJECT_UUID and OIDC_AUDIENCE. Restrict invocation through Cloud Run IAM. Send a Google ID token for the configured audience in Authorization Bearer. The verified subject identifies the caller. Never grant executors direct Firestore access.

POST /v1/{operation} with JSON task (immutable issue UUID), revision and unique request_id. Start with claim_task. Supply returned run and generation on subsequent calls. heartbeat renews up to the authorization deadline. save_checkpoint requires increasing sequence starting at 1 and the fields in FIELDS as nonempty strings. Use references only, never credentials. get_checkpoint returns the latest snapshot. release_claim requires a current checkpoint. complete_run additionally requires a trusted accepted_checkpoint pointer.

Only the control plane may publish authorizations/{task}. See the synthetic fixture for the document contract. Use short expirations. Revocation must be reflected here and live membership must be rechecked before any external effect. Claims serialize on task_execution. execution_runs retains lineage. checkpoints are immutable. Per-task requests record committed mutations. A 409 means inspect state before proceeding. A request receipt describes the original mutation and cannot authorize an external action.

A replacement needs explicit recover permission and matching previous and recovery_for run IDs. reserve_action records an allowlisted intent once per revision and name. Ambiguous intent blocks takeover. A separate authorized subject uses reconcile_task with verified_receipt evidence. No callback performs a provider operation. Unresolved receipts remain blocked for human review. Never retry uncertain paid actions.

## Remaining work
Integrate a trusted authorization writer, live role qualification, provider reconciliation, denial logging, checkpoint reference validation, budget enforcement and scheduling. Verify container, IAM, private deployment and laptop-off recovery. No launch or deployment approval implied.

## Linear eligibility
Set LINEAR_AUTHORIZATION via a read-only secret binding (full Authorization header value) and LINEAR_TEAM_UUID. Use immutable issue UUIDs. The trusted authorization writer must pin linear.updated_at (exact Linear updatedAt), linear.assignee_id (approved position account), linear.state_id and each actor's label_id. Only unstarted and started state types are eligible. Preserve explicit assignment, gate, dependency and executor checks in the trusted writer. Changes require reauthorization.

The API checks local scope before fetching a single issue, repeats the check on each transaction attempt and rejects changed Firestore policy versions. No queue scans or Linear writes. A 503 can indicate incomplete or unavailable Linear data. Linear and Firestore cannot commit atomically. Revalidate at the external effect boundary before enabling dispatch. Synthetic Linear responses cover scope rejection. Live authentication and GraphQL compatibility still require qualification.
