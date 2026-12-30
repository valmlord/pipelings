import os
import socket
import time

import pytest
from fastapi.testclient import TestClient
from httpx2 import Response
from sqlalchemy import make_url

from app.main import create_app

UNAVAILABLE = {"detail": "database unavailable"}
# Far above the endpoint's own time limit and far below the driver's default of 60 seconds.
SILENT_DATABASE_DEADLINE_SECONDS = 10


def get_health() -> Response:
    with TestClient(create_app()) as client:
        return client.get("/api/health")


def test_returns_200_when_the_database_answers() -> None:
    response = get_health()

    assert (response.status_code, response.json()) == (200, {"status": "ok"})


def test_returns_503_when_the_connection_is_refused(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("DATABASE_URL", "postgresql+asyncpg://user:password@127.0.0.1:1/database")

    response = get_health()

    assert (response.status_code, response.json()) == (503, UNAVAILABLE)


def test_returns_503_when_the_database_rejects_the_login(monkeypatch: pytest.MonkeyPatch) -> None:
    url = make_url(os.environ["DATABASE_URL"]).set(password="not-the-password")
    monkeypatch.setenv("DATABASE_URL", url.render_as_string(hide_password=False))

    response = get_health()

    assert (response.status_code, response.json()) == (503, UNAVAILABLE)


def test_returns_503_in_bounded_time_when_the_database_never_replies(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    # The kernel completes the TCP handshake for a listening socket, and nothing ever answers.
    with socket.create_server(("127.0.0.1", 0)) as silent_server:
        port = silent_server.getsockname()[1]
        monkeypatch.setenv(
            "DATABASE_URL", f"postgresql+asyncpg://user:password@127.0.0.1:{port}/database"
        )
        started_at = time.monotonic()

        response = get_health()
        elapsed_seconds = time.monotonic() - started_at

    assert (response.status_code, response.json()) == (503, UNAVAILABLE)
    assert elapsed_seconds < SILENT_DATABASE_DEADLINE_SECONDS
