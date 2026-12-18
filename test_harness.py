import os
import uuid
import threading
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
import pytest
from harness import create_app, firestore, FIELDS, OPS

assert os.environ["FIRESTORE_EMULATOR_HOST"].startswith("127.0.0.1:")
db = firestore.Client(project="demo-workforce")
project = "synthetic-v1"


@pytest.fixture(autouse=True)
def setup():
    global task, policy, state, app
    task = uuid.uuid4().hex
    policy = db.collection("authorizations").document(task)
    state = db.collection("task_execution").document(task)
    grant = dict(ops=sorted(OPS - {"reconcile_task"}), recover=True, actions=["post"])
    policy.set(
        dict(
            project=project,
            position="test",
            revision="v1",
            eligible=True,
            until=datetime.now(timezone.utc) + timedelta(hours=1),
            actors={"a": grant, "b": grant, "audit": {"ops": ["reconcile_task"]}},
        )
    )
    app = create_app(db, project, "demo", lambda t, aud: t, eligibility=lambda *_: True)


def call(op="claim_task", actor="a", expected=200, **kw):
    body = dict(task=task, revision="v1", request_id=uuid.uuid4().hex)
    body.update(kw)
    with app.test_client() as client:
        r = client.post(
            "/v1/" + op, json=body, headers={"Authorization": "Bearer " + actor}
        )
        if expected is None:
            return r.status_code
        assert r.status_code == expected, r.data
        return r.get_json()


def claim(**kw):
    r = call(**kw)
    return dict(run=r["run"], generation=r["generation"])


def save(c, actor="a", seq=1):
    return call(
        "save_checkpoint", actor, **c, sequence=seq, data={k: "fixture" for k in FIELDS}
    )


def expire(c):
    state.update({"expires": datetime.now(timezone.utc) - timedelta(seconds=1)})
    policy.update({"recovery_for": c["run"]})


def test_race():
    barrier = threading.Barrier(20)

    def compete(_):
        barrier.wait()
        return call(expected=None)

    with ThreadPoolExecutor(20) as pool:
        results = list(pool.map(compete, range(20)))
    assert sorted(results) == [200] + 19 * [409]


def test_resume():
    c = claim()
    save(c)
    expire(c)
    call("heartbeat", **c, expected=409)
    call(actor="b", expected=403)
    other = claim(actor="b", previous=c["run"])
    assert other["generation"] == 2
    call("release_claim", **c, expected=409)
    assert call("get_checkpoint", "b", **other)["checkpoint"]["run"] == c["run"]
    r = save(other, "b", 2)
    call("complete_run", "b", **other, expected=403)
    policy.update({"accepted_checkpoint": r["checkpoint"]})
    call("complete_run", "b", **other)
    call(expected=409)


def test_ambiguous_effect():
    c = claim()
    action = call("reserve_action", **c, name="post")["action"]
    expire(c)
    call(actor="b", previous=c["run"], expected=409)
    args = dict(action=action, evidence="provider-id")
    call("reconcile_task", "audit", **c, **args, expected=403)
    policy.update({"verified_receipt": args})
    call("reconcile_task", "audit", **c, **args)
    other = claim(actor="b", previous=c["run"])
    call("reserve_action", "b", **other, name="post", expected=409)


def test_scope():
    call(actor="", expected=401)
    call(actor="x", expected=403)
    call(revision="old", expected=403)
    policy.update({"project": "synthetic-token-factory"})
    call(expected=403)
    assert not state.get().exists
    policy.update({"project": project})
    c = claim()
    call("heartbeat", "b", **c, expected=409)
    policy.update({"eligible": False})
    call("heartbeat", **c, expected=403)


def test_retry_release():
    c = claim(request_id="once")
    assert c == claim(request_id="once")
    call("heartbeat", **c)
    call("save_checkpoint", **c, data={}, expected=400)
    save(c)
    call("release_claim", **c)
    call(request_id="once", expected=409)


def test_invalid_google_token():
    service = create_app(db, project, "demo", eligibility=lambda *_: True)
    with service.test_client() as client:
        response = client.post(
            "/v1/claim_task", json={}, headers={"Authorization": "Bearer invalid"}
        )
        assert response.status_code == 401
    assert not state.get().exists


def test_linear_boundary():
    global app
    from eligibility import linear_guard
    from unittest.mock import Mock

    issue = dict(
        id=task,
        archivedAt=None,
        updatedAt="v1",
        team={"id": "T"},
        project={"id": project},
        assignee={"id": "A"},
        state=dict(id="S", type="started"),
        labels={"nodes": [{"id": "L"}]},
    )
    response = Mock(status_code=200)
    response.json.return_value = {"data": {"issue": issue}}
    post = Mock(return_value=response)
    app = create_app(
        db,
        project,
        "demo",
        lambda t, a: t,
        eligibility=linear_guard("fixture", "T", post),
    )
    policy.update(
        {
            "linear": dict(updated_at="v1", assignee_id="A", state_id="S"),
            "actors.a.label_id": "L",
        }
    )
    call(actor="unlisted", expected=403)
    post.assert_not_called()
    for field, value in [
        ("project", {"id": "other"}),
        ("assignee", None),
        ("updatedAt", "v2"),
        ("archivedAt", "today"),
        ("labels", {"nodes": []}),
        ("state", dict(type="completed", id="S")),
    ]:
        old = issue[field]
        issue[field] = value
        call(expected=403)
        issue[field] = old
    response.status_code = 429
    call(expected=503)
    assert not state.get().exists
    response.status_code = 200
    c = claim()
    before = state.get().update_time
    issue["project"] = None
    call("heartbeat", **c, expected=403)
    assert state.get().update_time == before


def test_revoked_during_check():
    global app

    def revoke(*_):
        policy.update({"eligible": False})
        return True

    app = create_app(db, project, "demo", lambda t, a: t, eligibility=revoke)
    call(expected=403)
    assert not state.get().exists
