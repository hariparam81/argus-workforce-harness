"""Execution controller. Only trusted control-plane code may write authorizations."""

import hashlib
import random
import time
from google.api_core.exceptions import Aborted, GoogleAPICallError
import json
import re
import uuid
from datetime import timedelta
from flask import Flask, abort, request
from google.cloud import firestore
from google.auth.transport.requests import Request
from google.oauth2.id_token import verify_oauth2_token

OPS = {
    "claim_task",
    "heartbeat",
    "save_checkpoint",
    "get_checkpoint",
    "complete_run",
    "release_claim",
    "reconcile_task",
    "reserve_action",
}
FIELDS = {
    "completed",
    "remaining",
    "next",
    "artifacts",
    "blockers",
    "review",
    "budget",
    "permissions",
    "decisions",
    "tests",
    "repository",
}


def require(ok, status=409):
    if not ok:
        abort(status)


def digest(*parts):
    return hashlib.sha256(
        json.dumps(parts, sort_keys=True, allow_nan=False).encode()
    ).hexdigest()


def google_identity(token, audience):
    claims = verify_oauth2_token(token, Request(), audience=audience)
    return claims["sub"]


def create_app(db, project, audience, identity=google_identity, *, eligibility):
    if not project or not audience:
        raise ValueError("Explicit project and audience required")
    app = Flask(__name__)
    app.config["MAX_CONTENT_LENGTH"] = 32768

    @app.post("/v1/<op>")
    def handle(op):
        require(op in OPS, 404)
        auth = request.headers.get("Authorization", "")
        require(auth.startswith("Bearer ") and len(auth) > 7, 401)
        try:
            actor = identity(auth[7:], audience)
        except Exception:
            abort(401)
        require(isinstance(actor, str) and actor, 401)
        body = request.get_json()
        require(isinstance(body, dict), 400)
        task = body.get("task")
        require(
            isinstance(task, str) and re.fullmatch(r"[a-zA-Z0-9-]{1,100}", task), 400
        )
        revision = body.get("revision")
        require(isinstance(revision, str) and revision, 400)
        key = body.get("request_id")
        require(isinstance(key, str) and 0 < len(key) <= 128, 400)
        try:
            fingerprint = digest(op, body)
        except ValueError:
            abort(400)
        state = db.collection("task_execution").document(task)
        receipt = state.collection("requests").document(digest(actor, key))
        policy = db.collection("authorizations").document(task)

        @firestore.transactional
        def execute(tx, checked_version):
            def read(ref):
                return ref.get(transaction=tx).to_dict() or {}

            snap = policy.get(transaction=tx)
            require(snap.update_time == checked_version, 403)
            rule = snap.to_dict() or {}
            now = snap.read_time
            grant = rule.get("actors", {}).get(actor, {})
            require(
                rule.get("project") == project
                and rule.get("revision") == revision
                and rule.get("eligible") is True
                and rule.get("position")
                and rule.get("until", now) > now
                and op in grant.get("ops", []),
                403,
            )
            s = read(state)
            require(
                not s or s["revision"] == revision and s["position"] == rule["position"]
            )
            old = read(receipt)
            if old:
                require(old["hash"] == fingerprint)
                require(old["generation"] == s["generation"])
                if op not in ("release_claim", "complete_run"):
                    require(s["status"] == "active" and s["expires"] > now)
                return old["result"]

            expiry = min(rule["until"], now + timedelta(seconds=600))
            if op == "claim_task":
                require(
                    not s
                    or s["status"] == "released"
                    or s["status"] == "active"
                    and s["expires"] <= now
                )
                require(not s.get("pending"))
                previous = s.get("run")
                if previous:
                    require(
                        grant.get("recover") is True
                        and body.get("previous") == previous
                        and rule.get("recovery_for") == previous,
                        403,
                    )
                    if s["status"] == "active":
                        tx.update(
                            db.collection("execution_runs").document(previous),
                            {"status": "expired", "ended": now},
                        )
                s.update(
                    run=uuid.uuid4().hex,
                    generation=s.get("generation", 0) + 1,
                    owner=actor,
                    expires=expiry,
                    status="active",
                    revision=revision,
                    position=rule["position"],
                )
                tx.create(
                    db.collection("execution_runs").document(s["run"]),
                    dict(s, task=task, previous=previous, started=now),
                )
            else:
                require(
                    s
                    and body.get("run") == s["run"]
                    and type(body.get("generation")) is int
                    and body["generation"] == s["generation"]
                )
                if op == "reconcile_task":
                    require(s.get("pending") and s["pending"] == body.get("action"))
                    evidence = body.get("evidence")
                    require(
                        actor != s["owner"]
                        and isinstance(evidence, str)
                        and evidence.strip()
                        and rule.get("verified_receipt")
                        == {"action": s["pending"], "evidence": evidence},
                        403,
                    )
                    tx.update(
                        state.collection("actions").document(s["pending"]),
                        {"evidence": evidence, "verified": now},
                    )
                    s["pending"] = None
                else:
                    require(
                        actor == s["owner"]
                        and s["status"] == "active"
                        and s["expires"] > now
                    )
                    if op == "get_checkpoint":
                        return {
                            "checkpoint": (
                                read(
                                    db.collection("checkpoints").document(
                                        s["checkpoint"]
                                    )
                                )
                                if s.get("checkpoint")
                                else None
                            )
                        }
                    if op == "heartbeat":
                        s["expires"] = expiry
                    elif op == "save_checkpoint":
                        data = body.get("data")
                        require(
                            isinstance(data, dict)
                            and set(data) == FIELDS
                            and all(
                                isinstance(v, str) and v.strip() for v in data.values()
                            ),
                            400,
                        )
                        seq = s.get("sequence", 0) + 1
                        require(body.get("sequence") == seq)
                        ref = db.collection("checkpoints").document(digest(task, seq))
                        tx.create(
                            ref,
                            dict(
                                task=task,
                                revision=revision,
                                position=s["position"],
                                run=s["run"],
                                generation=s["generation"],
                                owner=actor,
                                sequence=seq,
                                data=data,
                                created=now,
                            ),
                        )
                        s.update(checkpoint=ref.id, sequence=seq, saved_by=s["run"])
                    elif op == "reserve_action":
                        name = body.get("name")
                        require(
                            isinstance(name, str) and name in grant.get("actions", []),
                            403,
                        )
                        action = digest(task, revision, name)
                        ref = state.collection("actions").document(action)
                        require(not s.get("pending") and not read(ref))
                        tx.create(ref, {"name": name, "run": s["run"], "created": now})
                        s["pending"] = action
                    else:
                        require(not s.get("pending") and s.get("saved_by") == s["run"])
                        if op == "complete_run":
                            require(
                                rule.get("accepted_checkpoint") == s["checkpoint"], 403
                            )
                        s["status"] = "done" if op == "complete_run" else "released"
                        tx.update(
                            db.collection("execution_runs").document(s["run"]),
                            {"status": s["status"], "ended": now},
                        )
            result = {k: s[k] for k in ("run", "generation", "status", "expires")}
            result.update(checkpoint=s.get("checkpoint"), action=s.get("pending"))
            tx.set(state, s)
            tx.create(
                receipt,
                dict(
                    hash=fingerprint,
                    generation=s["generation"],
                    op=op,
                    actor=actor,
                    created=now,
                    result=result,
                ),
            )
            return result

        # Retry only confirmed transaction aborts. No external calls in execute.
        # Randomize retries so competing workers do not reacquire locks together.
        for attempt in range(6):
            try:
                # Never query a caller-selected issue without explicit local scope.
                checked = policy.get()
                rule = checked.to_dict() or {}
                grant = rule.get("actors", {}).get(actor, {})
                require(
                    rule.get("project") == project
                    and rule.get("revision") == revision
                    and rule.get("eligible") is True
                    and rule.get("position")
                    and rule.get("until", checked.read_time) > checked.read_time
                    and op in grant.get("ops", []),
                    403,
                )
                try:
                    allowed = eligibility(task, rule, grant)
                except Exception:
                    abort(503)
                require(allowed is True, 403)
                return execute(db.transaction(max_attempts=1), checked.update_time)
            except ValueError as exc:
                if not isinstance(exc.__cause__, Aborted):
                    raise
            except Aborted:
                pass
            except GoogleAPICallError:
                abort(503)
            time.sleep(random.uniform(0.02, min(1.5, 0.15 * 2**attempt)))
        abort(503)

    return app
