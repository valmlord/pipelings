from collections.abc import Iterator

import pytest
from alembic import command
from alembic.config import Config
from fake_github import CLIENT_ID, CLIENT_SECRET, PUBLIC_URL, FakeGitHub, open_client
from fastapi.testclient import TestClient
from throwaway_database import ALEMBIC_INI, run_sql, throwaway_database

from app.models import Base


@pytest.fixture(scope="session")
def migrated_database_url() -> Iterator[str]:
    with throwaway_database("pipelings_api_test") as url:
        with pytest.MonkeyPatch.context() as patch:
            patch.setenv("DATABASE_URL", url)
            command.upgrade(Config(ALEMBIC_INI), "head")
        yield url


@pytest.fixture
def database_url(migrated_database_url: str, monkeypatch: pytest.MonkeyPatch) -> str:
    # Never through DATABASE_URL: before this fixture it points at the developer's database.
    tables = ", ".join(Base.metadata.tables)
    run_sql(migrated_database_url, f"TRUNCATE {tables} CASCADE")
    monkeypatch.setenv("DATABASE_URL", migrated_database_url)
    return migrated_database_url


@pytest.fixture
def github() -> FakeGitHub:
    return FakeGitHub()


@pytest.fixture
def app_environment(database_url: str, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("PUBLIC_URL", PUBLIC_URL)
    monkeypatch.setenv("GITHUB_CLIENT_ID", CLIENT_ID)
    monkeypatch.setenv("GITHUB_CLIENT_SECRET", CLIENT_SECRET)
    # Unset, so that the production defaults are what the tests see.
    monkeypatch.delenv("SESSION_COOKIE_NAME", raising=False)
    monkeypatch.delenv("COOKIE_SECURE", raising=False)


@pytest.fixture
def client(app_environment: None, github: FakeGitHub) -> Iterator[TestClient]:
    with open_client(github) as test_client:
        yield test_client
