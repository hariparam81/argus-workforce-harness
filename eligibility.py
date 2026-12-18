"""Read-only Linear assignment check. Never enumerate the team's queue."""

import requests

QUERY = """query Eligibility($id: String!) {
 issue(id: $id) {
  id updatedAt archivedAt project { id } team { id } assignee { id }
  state { id type } labels(first: 50) { nodes { id } }
 }
}"""


def linear_guard(token, team, post=requests.post):
    if not token or not team:
        raise ValueError("Missing Linear token or team")

    def check(task, rule, grant):
        response = post(
            "https://api.linear.app/graphql",
            headers={"Authorization": token},
            json={"query": QUERY, "variables": {"id": task}},
            allow_redirects=False,
            timeout=(2, 4),
        )
        if response.status_code != 200:
            raise ConnectionError("Linear unavailable")
        payload = response.json()
        if payload.get("errors"):
            raise ConnectionError("Incomplete Linear response")
        issue = payload["data"]["issue"]
        if not issue:
            return False
        expected = rule["linear"]
        return (
            issue["id"] == task
            and issue["archivedAt"] is None
            and issue["updatedAt"] == expected["updated_at"]
            and issue["team"]["id"] == team
            and (issue["project"] or {}).get("id") == rule["project"]
            and expected["assignee_id"]
            and (issue["assignee"] or {}).get("id") == expected["assignee_id"]
            and issue["state"]["type"] in ("unstarted", "started")
            and issue["state"]["id"] == expected["state_id"]
            and grant["label_id"] in {row["id"] for row in issue["labels"]["nodes"]}
        )

    return check
