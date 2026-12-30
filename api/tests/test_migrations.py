import asyncio
import os
from collections.abc import Iterator
from pathlib import Path

import pytest
from alembic import command
from alembic.config import Config
from alembic.script import ScriptDirectory
from sqlalchemy import make_url, text
from sqlalchemy.ext.asyncio import create_async_engine

THROWAWAY_DATABASE = "pipelings_migrations_test"
ALEMBIC_INI = Path(__file__).parents[1] / "alembic.ini"


async def execute(url: str, statement: str) -> list[str]:
    engine = create_async_engine(url, isolation_level="AUTOCOMMIT")
    try:
        async with engine.connect() as connection:
            result = await connection.execute(text(statement))
            return [str(value) for value in result.scalars()] if result.returns_rows else []
    finally:
        await engine.dispose()


def applied_revisions(url: str) -> list[str]:
    version_table = "SELECT tablename FROM pg_tables WHERE tablename = 'alembic_version'"
    if not asyncio.run(execute(url, version_table)):
        return []
    return asyncio.run(execute(url, "SELECT version_num FROM alembic_version"))


@pytest.fixture
def empty_database_url(monkeypatch: pytest.MonkeyPatch) -> Iterator[str]:
    admin_url = os.environ["DATABASE_URL"]
    url = make_url(admin_url).set(database=THROWAWAY_DATABASE).render_as_string(hide_password=False)
    drop = f"DROP DATABASE IF EXISTS {THROWAWAY_DATABASE} WITH (FORCE)"
    asyncio.run(execute(admin_url, drop))
    asyncio.run(execute(admin_url, f"CREATE DATABASE {THROWAWAY_DATABASE}"))
    # The migrations read only this variable: left as it was, they would run on the developer's data.
    monkeypatch.setenv("DATABASE_URL", url)
    yield url
    asyncio.run(execute(admin_url, drop))


def test_migrations_upgrade_an_empty_database_to_head_and_back_to_base(
    empty_database_url: str,
) -> None:
    config = Config(ALEMBIC_INI)

    command.upgrade(config, "head")
    revisions_at_head = applied_revisions(empty_database_url)
    command.downgrade(config, "base")
    revisions_at_base = applied_revisions(empty_database_url)

    assert revisions_at_head == [ScriptDirectory.from_config(config).get_current_head()]
    assert revisions_at_base == []
