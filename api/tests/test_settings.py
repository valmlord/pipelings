import pytest
from pydantic import ValidationError

from app.main import create_app

PASSWORD = "s3cret-password"
UNSUPPORTED_URL = f"mysql://user:{PASSWORD}@host/database"
PRODUCTION_SETTINGS = {
    "PUBLIC_URL": "https://pipelings.example",
    "GITHUB_CLIENT_ID": "test-client-id",
    "GITHUB_CLIENT_SECRET": "test-client-secret",
    "SESSION_COOKIE_NAME": "__Host-session",
    "COOKIE_SECURE": "true",
}


def test_refuses_to_start_without_a_database_url(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("DATABASE_URL")

    with pytest.raises(ValidationError, match="database_url"):
        create_app()


def test_refuses_to_start_with_another_url_scheme(monkeypatch: pytest.MonkeyPatch) -> None:
    # Without the driver in the scheme SQLAlchemy would pick another driver.
    monkeypatch.setenv("DATABASE_URL", "postgresql://user:password@host/database")

    with pytest.raises(ValidationError, match="database_url"):
        create_app()


def test_keeps_the_password_out_of_the_refusal_message(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("DATABASE_URL", UNSUPPORTED_URL)

    with pytest.raises(ValidationError) as refusal:
        create_app()

    assert PASSWORD not in str(refusal.value)


@pytest.mark.parametrize(
    ("variable", "value"),
    [
        pytest.param("PUBLIC_URL", "http://pipelings.example", id="public-host-over-http"),
        pytest.param("SESSION_COOKIE_NAME", "pipelings-session", id="public-host-without-prefix"),
        pytest.param("PUBLIC_URL", "https://pipelings.example/app", id="public-url-with-a-path"),
        pytest.param("COOKIE_SECURE", "false", id="host-prefix-without-secure"),
    ],
)
def test_refuses_to_start_with_an_unsafe_setting(
    monkeypatch: pytest.MonkeyPatch, variable: str, value: str
) -> None:
    for name, valid in PRODUCTION_SETTINGS.items():
        monkeypatch.setenv(name, valid)
    create_app()
    monkeypatch.setenv(variable, value)

    with pytest.raises(ValidationError):
        create_app()
