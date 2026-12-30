from collections.abc import Iterator

import pytest
from alembic import command
from alembic.config import Config
from alembic.script import ScriptDirectory
from throwaway_database import ALEMBIC_INI, run_sql, throwaway_database


def applied_revisions(url: str) -> list[object]:
    version_table = "SELECT tablename FROM pg_tables WHERE tablename = 'alembic_version'"
    if not run_sql(url, version_table):
        return []
    return [row[0] for row in run_sql(url, "SELECT version_num FROM alembic_version")]


@pytest.fixture
def empty_database_url(monkeypatch: pytest.MonkeyPatch) -> Iterator[str]:
    with throwaway_database("pipelings_migrations_test") as url:
        # The migrations read only this variable: left as it was, they would run on the developer's data.
        monkeypatch.setenv("DATABASE_URL", url)
        yield url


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


def test_models_match_the_migrated_schema(empty_database_url: str) -> None:
    config = Config(ALEMBIC_INI)
    command.upgrade(config, "head")

    # Raises when autogenerate would still produce an operation.
    command.check(config)
