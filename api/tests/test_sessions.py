import hashlib
from datetime import timedelta

import httpx2
import pytest
from fake_github import PUBLIC_URL, SESSION_COOKIE, Account, Email, FakeGitHub, sign_in
from fastapi.testclient import TestClient
from throwaway_database import run_sql

SAME_ORIGIN = {"sec-fetch-site": "same-origin"}
NOT_SIGNED_IN = {"detail": "Not signed in."}
CROSS_ORIGIN = {"detail": "Cross-origin requests are not allowed."}
LIFETIME = timedelta(days=30)


def cookie(token: str) -> dict[str, str]:
    return {"cookie": f"{SESSION_COOKIE}={token}"}


def me(client: TestClient, token: str) -> int:
    return client.get("/api/me", headers=cookie(token)).status_code


def post(
    client: TestClient, path: str, token: str, headers: dict[str, str] = SAME_ORIGIN
) -> httpx2.Response:
    return client.post(path, headers={**cookie(token), **headers})


def token_hash(token: str) -> bytes:
    return hashlib.sha256(token.encode()).digest()


def stored_hashes(database_url: str) -> set[object]:
    return {row[0] for row in run_sql(database_url, "SELECT token_hash FROM user_sessions")}


def expire_all_sessions(database_url: str) -> None:
    run_sql(database_url, "UPDATE user_sessions SET expires_at = now() - interval '1 second'")


def someone_else() -> Account:
    return Account(id=2002, emails=(Email("grace@example.com"),))


def test_stores_only_the_hash_of_the_session_token(
    client: TestClient, github: FakeGitHub, database_url: str
) -> None:
    token = sign_in(client, github)

    assert stored_hashes(database_url) == {token_hash(token)}


def test_logout_ends_this_session_and_leaves_the_other_device(
    client: TestClient, github: FakeGitHub
) -> None:
    this_device = sign_in(client, github)
    other_device = sign_in(client, github)

    response = post(client, "/api/auth/logout", this_device)

    assert response.status_code == 204
    assert (me(client, this_device), me(client, other_device)) == (401, 200)


def test_logout_all_ends_every_session_of_the_user_only(
    client: TestClient, github: FakeGitHub
) -> None:
    first_device = sign_in(client, github)
    second_device = sign_in(client, github)
    github.account = someone_else()
    bystander = sign_in(client, github)

    response = post(client, "/api/auth/logout-all", first_device)

    assert response.status_code == 204
    assert [me(client, t) for t in (first_device, second_device, bystander)] == [401, 401, 200]
    repeated = post(client, "/api/auth/logout-all", first_device)
    assert (repeated.status_code, repeated.json()) == (401, NOT_SIGNED_IN)


def test_session_lasts_thirty_days_from_sign_in_and_use_does_not_extend_it(
    client: TestClient, github: FakeGitHub, database_url: str
) -> None:
    token = sign_in(client, github)
    rows = run_sql(database_url, "SELECT expires_at - now() FROM user_sessions")
    assert len(rows) == 1
    remaining = rows[0][0]
    assert isinstance(remaining, timedelta)
    assert LIFETIME - timedelta(minutes=1) < remaining <= LIFETIME
    run_sql(database_url, "UPDATE user_sessions SET expires_at = now() + interval '1 day'")
    before = run_sql(database_url, "SELECT expires_at FROM user_sessions")

    status = me(client, token)

    assert status == 200
    assert run_sql(database_url, "SELECT expires_at FROM user_sessions") == before


@pytest.mark.parametrize("presented", ["expired", "unknown", "none"])
def test_is_not_signed_in_without_a_live_session(
    client: TestClient, github: FakeGitHub, database_url: str, presented: str
) -> None:
    token = sign_in(client, github)
    if presented == "expired":
        expire_all_sessions(database_url)
    headers = {"expired": cookie(token), "unknown": cookie("A" * 43), "none": {}}[presented]

    response = client.get("/api/me", headers=headers)

    assert (response.status_code, response.json()) == (401, NOT_SIGNED_IN)


def test_sign_in_removes_the_expired_sessions_of_that_user_only(
    client: TestClient, github: FakeGitHub, database_url: str
) -> None:
    sign_in(client, github)
    ada = github.account
    github.account = someone_else()
    bystander = sign_in(client, github)
    expire_all_sessions(database_url)
    github.account = ada

    new = sign_in(client, github)

    assert stored_hashes(database_url) == {token_hash(bystander), token_hash(new)}


@pytest.mark.parametrize(
    "headers",
    [
        pytest.param({"sec-fetch-site": "same-site"}, id="same-site"),
        pytest.param({"sec-fetch-site": "cross-site"}, id="cross-site"),
        pytest.param(
            {"sec-fetch-site": "cross-site", "origin": PUBLIC_URL}, id="cross-site-right-origin"
        ),
        pytest.param({"origin": "https://evil.example"}, id="foreign-origin"),
        pytest.param({}, id="neither-header"),
    ],
)
def test_refuses_to_sign_out_for_a_cross_origin_request(
    client: TestClient, github: FakeGitHub, headers: dict[str, str]
) -> None:
    token = sign_in(client, github)

    responses = [
        post(client, path, token, headers) for path in ("/api/auth/logout", "/api/auth/logout-all")
    ]

    assert [(r.status_code, r.json()) for r in responses] == [(403, CROSS_ORIGIN)] * 2
    assert me(client, token) == 200


@pytest.mark.parametrize(
    "headers",
    [
        pytest.param(SAME_ORIGIN, id="same-origin"),
        pytest.param({"origin": PUBLIC_URL}, id="right-origin-without-fetch-metadata"),
    ],
)
def test_signs_out_for_a_same_origin_request(
    client: TestClient, github: FakeGitHub, headers: dict[str, str]
) -> None:
    token = sign_in(client, github)

    response = post(client, "/api/auth/logout", token, headers)

    assert response.status_code == 204
    assert me(client, token) == 401


def test_logout_without_a_session_succeeds(client: TestClient) -> None:
    response = client.post("/api/auth/logout", headers=SAME_ORIGIN)

    assert response.status_code == 204
