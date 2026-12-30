import asyncio
import time
from collections.abc import Awaitable, Callable
from urllib.parse import parse_qsl, urlsplit

import httpx2
import pytest
from fake_github import (
    ATTEMPT_COOKIE,
    CLIENT_ID,
    PUBLIC_URL,
    SESSION_COOKIE,
    Account,
    Email,
    FakeGitHub,
    begin_sign_in,
    code_challenge,
    open_client,
    sign_in,
)
from fastapi.testclient import TestClient
from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncEngine, create_async_engine
from throwaway_database import run_sql

from app import github as github_exchange

NO_LONGER_VALID = "This sign-in is no longer valid. Start again."
CANCELLED = "The sign-in was cancelled on GitHub."
NOT_ACCEPTED = "GitHub did not accept this sign-in. Start again."
NO_EMAIL = (
    "GitHub did not give us a verified email address we can use. Set a verified primary "
    "email on GitHub, not its noreply address, allow access to it, and sign in again."
)
UNAVAILABLE = "GitHub could not complete the sign-in. Try again in a few minutes."
EMAIL_TAKEN = "This email address already belongs to another account."
DATABASE_FAILED = "The sign-in failed on our side. Try again."

FOREIGN_STATE = "A" * 43
FLAGS = {"httponly", "samesite=lax", "path=/", "secure"}
LOCK_WAIT_DEADLINE_SECONDS = 5

# (parts of the attempt cookie, code, state) -> (cookie value or None, callback query)
Forge = Callable[[list[str], str, str], tuple[str | None, dict[str, str]]]


def cookies_set(response: httpx2.Response) -> dict[str, set[str]]:
    cookies = {}
    for header in response.headers.get_list("set-cookie"):
        pair, *attributes = header.split("; ")
        lowered = {attribute.lower() for attribute in attributes}
        cookies[pair.split("=")[0]] = {a for a in lowered if not a.startswith("expires=")}
    return cookies


def users(database_url: str) -> list[tuple[object, ...]]:
    return run_sql(database_url, "SELECT email FROM users ORDER BY id")


def session_count(database_url: str) -> object:
    return run_sql(database_url, "SELECT count(*) FROM user_sessions")[0][0]


def assert_refused(response: httpx2.Response, status: int, detail: str) -> None:
    assert response.status_code == status
    assert response.json() == {"detail": detail}
    cookies = cookies_set(response)
    assert SESSION_COOKIE not in cookies
    assert "max-age=0" in cookies.get(ATTEMPT_COOKIE, set())


def call_back_with(client: TestClient, github: FakeGitHub, forge: Forge) -> httpx2.Response:
    query = dict(parse_qsl(urlsplit(begin_sign_in(client, github)).query))
    parts = client.cookies[ATTEMPT_COOKIE].split(".", 2)
    client.cookies.clear()
    cookie, sent = forge(parts, query["code"], query["state"])
    headers = {} if cookie is None else {"cookie": f"{ATTEMPT_COOKIE}={cookie}"}
    return client.get("/api/auth/github/callback", params=sent, headers=headers)


def test_start_sends_the_browser_to_github_with_the_sign_in_parameters(client: TestClient) -> None:
    response = client.get("/api/auth/github/start")

    assert response.status_code == 303
    location = urlsplit(response.headers["location"])
    state, verifier, _ = client.cookies[ATTEMPT_COOKIE].split(".", 2)
    assert f"{location.scheme}://{location.netloc}{location.path}" == (
        "https://github.com/login/oauth/authorize"
    )
    assert dict(parse_qsl(location.query)) == {
        "client_id": CLIENT_ID,
        "redirect_uri": f"{PUBLIC_URL}/api/auth/github/callback",
        "scope": "user:email",
        "state": state,
        "code_challenge": code_challenge(verifier),
        "code_challenge_method": "S256",
    }
    assert (len(state), len(verifier)) == (43, 43)


def test_first_sign_in_creates_the_user_and_returns_to_the_asked_path(
    client: TestClient, github: FakeGitHub, database_url: str
) -> None:
    response = client.get(begin_sign_in(client, github, return_to="/a.b?c=d"))

    assert (response.status_code, response.headers.get("location")) == (303, "/a.b?c=d")
    me = client.get("/api/me")
    assert (me.status_code, me.json()) == (200, {"email": "ada@example.com"})
    assert me.headers["cache-control"] == "no-store"
    assert users(database_url) == [("ada@example.com",)]
    identities = run_sql(database_url, "SELECT github_id FROM github_identities")
    assert identities == [(github.account.id,)]


def test_cookies_are_set_and_cleared_with_the_production_flags(
    client: TestClient, github: FakeGitHub
) -> None:
    start = client.get("/api/auth/github/start")
    callback = client.get(github.approve(start.headers.get("location", "")))
    logout = client.post("/api/auth/logout", headers={"sec-fetch-site": "same-origin"})

    assert cookies_set(start) == {ATTEMPT_COOKIE: FLAGS | {"max-age=600"}}
    assert cookies_set(callback) == {
        SESSION_COOKIE: FLAGS | {"max-age=2592000"},
        ATTEMPT_COOKIE: FLAGS | {"max-age=0"},
    }
    assert cookies_set(logout) == {SESSION_COOKIE: FLAGS | {"max-age=0"}}


def test_returning_user_is_found_by_github_id_and_keeps_the_first_email(
    client: TestClient, github: FakeGitHub, database_url: str
) -> None:
    sign_in(client, github)
    github.account = Account(emails=(Email("new@example.com"),))

    token = sign_in(client, github)

    me = client.get("/api/me", headers={"cookie": f"{SESSION_COOKIE}={token}"})
    assert me.json() == {"email": "ada@example.com"}
    assert users(database_url) == [("ada@example.com",)]


@pytest.mark.parametrize(
    "forge",
    [
        pytest.param(
            lambda parts, code, state: (".".join(parts), {"code": code, "state": FOREIGN_STATE}),
            id="state-of-another-attempt",
        ),
        pytest.param(
            lambda parts, code, state: (".".join(parts), {"code": code}), id="missing-state"
        ),
        pytest.param(
            lambda parts, code, state: (".".join(parts), {"code": code, "state": "é"}),
            id="non-ascii-state",
        ),
        pytest.param(
            lambda parts, code, state: (None, {"code": code, "state": state}),
            id="no-attempt-cookie",
        ),
        pytest.param(
            lambda parts, code, state: (".".join(parts[:2]), {"code": code, "state": state}),
            id="cookie-of-two-parts",
        ),
        pytest.param(
            lambda parts, code, state: (
                ".".join([*parts[:2], "%2F%2Fevil.example"]),
                {"code": code, "state": state},
            ),
            id="external-return-path-in-cookie",
        ),
    ],
)
def test_refuses_a_callback_that_does_not_match_the_sign_in_attempt(
    client: TestClient, github: FakeGitHub, database_url: str, forge: Forge
) -> None:
    response = call_back_with(client, github, forge)

    assert_refused(response, 400, NO_LONGER_VALID)
    assert session_count(database_url) == 0


def test_refuses_a_sign_in_with_another_pkce_verifier(
    client: TestClient, github: FakeGitHub, database_url: str
) -> None:
    response = call_back_with(
        client,
        github,
        lambda parts, code, state: (
            ".".join([parts[0], "B" * 43, parts[2]]),
            {"code": code, "state": state},
        ),
    )

    assert_refused(response, 400, NOT_ACCEPTED)
    assert session_count(database_url) == 0


@pytest.mark.parametrize(
    ("account", "exchange_error"),
    [
        pytest.param(
            Account(
                emails=(
                    Email("ada@example.com", verified=False),
                    Email("other@example.com", primary=False),
                )
            ),
            None,
            id="unverified-primary",
        ),
        pytest.param(
            Account(emails=(Email("1+ada@Users.NoReply.GitHub.com"),)), None, id="noreply-primary"
        ),
        pytest.param(Account(scope="read:user"), None, id="email-scope-withheld"),
        pytest.param(Account(), "unverified_user_email", id="exchange-reports-unverified-email"),
    ],
)
def test_refuses_an_account_without_a_usable_email(
    client: TestClient,
    github: FakeGitHub,
    database_url: str,
    account: Account,
    exchange_error: str | None,
) -> None:
    async def report_error(_: httpx2.Request) -> httpx2.Response | None:
        return httpx2.Response(200, json={"error": exchange_error}) if exchange_error else None

    github.account = account
    github.interrupt = report_error

    response = client.get(begin_sign_in(client, github))

    assert_refused(response, 403, NO_EMAIL)
    assert users(database_url) == []


def test_refuses_an_email_that_belongs_to_another_account(
    client: TestClient, github: FakeGitHub, database_url: str
) -> None:
    sign_in(client, github)
    github.account = Account(id=2002, emails=(Email("Ada@Example.com"),))

    response = client.get(begin_sign_in(client, github))

    assert_refused(response, 409, EMAIL_TAKEN)
    assert users(database_url) == [("ada@example.com",)]
    assert session_count(database_url) == 1


async def wait_for_lock_wait(engine: AsyncEngine, request: asyncio.Task[httpx2.Response]) -> None:
    waiting = text(
        "SELECT count(*) FROM pg_stat_activity "
        "WHERE datname = current_database() AND wait_event_type = 'Lock'"
    )
    deadline = time.monotonic() + LOCK_WAIT_DEADLINE_SECONDS
    while not request.done() and time.monotonic() < deadline:
        async with engine.connect() as observer:
            if await observer.scalar(waiting):
                return
        await asyncio.sleep(0.02)


def call_back_while_winner_is_uncommitted(
    database_url: str, client: TestClient, callback_url: str, winner_github_id: int
) -> httpx2.Response:
    """Send the callback while another transaction holds the same email, then commit that one."""

    async def race() -> httpx2.Response:
        engine = create_async_engine(database_url)
        try:
            async with engine.connect() as winner:
                user_id = await winner.scalar(
                    text("INSERT INTO users (email) VALUES ('ada@example.com') RETURNING id")
                )
                await winner.execute(
                    text("INSERT INTO github_identities (github_id, user_id) VALUES (:g, :u)"),
                    {"g": winner_github_id, "u": user_id},
                )
                request = asyncio.create_task(asyncio.to_thread(client.get, callback_url))
                await wait_for_lock_wait(engine, request)
                await winner.commit()
                return await request
        finally:
            await engine.dispose()

    return asyncio.run(race())


def test_refuses_an_email_taken_by_a_sign_in_that_is_still_committing(
    client: TestClient, github: FakeGitHub, database_url: str
) -> None:
    callback_url = begin_sign_in(client, github)

    response = call_back_while_winner_is_uncommitted(database_url, client, callback_url, 2002)

    assert_refused(response, 409, EMAIL_TAKEN)
    assert users(database_url) == [("ada@example.com",)]


def test_parallel_first_sign_ins_of_one_person_give_one_user(
    client: TestClient, github: FakeGitHub, database_url: str
) -> None:
    callback_url = begin_sign_in(client, github)

    response = call_back_while_winner_is_uncommitted(
        database_url, client, callback_url, github.account.id
    )

    assert response.status_code == 303
    assert users(database_url) == [("ada@example.com",)]
    assert session_count(database_url) == 1


@pytest.mark.parametrize(
    ("query", "status", "detail"),
    [
        pytest.param({"error": "access_denied"}, 403, CANCELLED, id="access-denied"),
        # With a code GitHub would accept, so that only the error can refuse it.
        pytest.param({"error": "application_suspended"}, 400, NOT_ACCEPTED, id="other-error"),
    ],
)
def test_refuses_a_callback_that_reports_an_error(
    client: TestClient,
    github: FakeGitHub,
    database_url: str,
    query: dict[str, str],
    status: int,
    detail: str,
) -> None:
    def add_error(parts: list[str], code: str, state: str) -> tuple[str, dict[str, str]]:
        sent = {**query, "state": state}
        if query["error"] != "access_denied":
            sent["code"] = code
        return ".".join(parts), sent

    response = call_back_with(client, github, add_error)

    assert_refused(response, status, detail)
    assert session_count(database_url) == 0


async def time_out(request: httpx2.Request) -> httpx2.Response | None:
    raise httpx2.ReadTimeout("", request=request)


async def answer_html_error(_: httpx2.Request) -> httpx2.Response | None:
    return httpx2.Response(500, html="<h1>Unicorn!</h1>")


async def answer_slowly(_: httpx2.Request) -> httpx2.Response | None:
    await asyncio.sleep(1)
    return None


@pytest.mark.parametrize("failure", [time_out, answer_html_error, answer_slowly])
def test_answers_502_when_github_fails(
    client: TestClient,
    github: FakeGitHub,
    database_url: str,
    monkeypatch: pytest.MonkeyPatch,
    failure: Callable[[httpx2.Request], Awaitable[httpx2.Response | None]],
) -> None:
    monkeypatch.setattr(github_exchange, "GITHUB_TIMEOUT_SECONDS", 0.2)
    github.interrupt = failure

    response = client.get(begin_sign_in(client, github))

    assert_refused(response, 502, UNAVAILABLE)
    assert users(database_url) == []


@pytest.mark.parametrize("return_to", ["//evil.example", "/\\evil.example", "https://evil.example"])
def test_start_refuses_a_return_path_that_leaves_the_site(
    client: TestClient, return_to: str
) -> None:
    response = client.get("/api/auth/github/start", params={"return_to": return_to})

    assert response.status_code == 422


def test_answers_503_and_drops_the_attempt_when_the_database_is_unreachable(
    app_environment: None, github: FakeGitHub, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("DATABASE_URL", "postgresql+asyncpg://user:password@127.0.0.1:1/database")

    with open_client(github) as client:
        response = client.get(begin_sign_in(client, github))

    assert_refused(response, 503, DATABASE_FAILED)


def test_cookies_github_sets_for_one_person_are_not_sent_for_the_next(
    client: TestClient, github: FakeGitHub
) -> None:
    sign_in(client, github)
    github.account = Account(id=2002, emails=(Email("grace@example.com"),))

    sign_in(client, github)

    assert len(github.token_requests) == 2
    assert "cookie" not in github.token_requests[1].headers
