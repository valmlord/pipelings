import pytest
from pydantic import ValidationError

from app.main import create_app

PASSWORD = "s3cret-password"
UNSUPPORTED_URL = f"mysql://user:{PASSWORD}@host/database"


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
