from eligibility import linear_guard
import os
from harness import create_app, firestore

if os.getenv("FIRESTORE_EMULATOR_HOST"):
    raise RuntimeError("Production entrypoint cannot use the emulator")
app = create_app(
    firestore.Client(
        project=os.environ["GOOGLE_CLOUD_PROJECT"],
        database=os.environ["FIRESTORE_DATABASE"],
    ),
    os.environ["ALLOWED_PROJECT_UUID"],
    os.environ["OIDC_AUDIENCE"],
    eligibility=linear_guard(
        os.environ["LINEAR_AUTHORIZATION"], os.environ["LINEAR_TEAM_UUID"]
    ),
)
