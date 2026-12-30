import asyncio
import os
from collections.abc import Iterator
from contextlib import contextmanager
from pathlib import Path

from sqlalchemy import make_url, text
from sqlalchemy.ext.asyncio import create_async_engine

ALEMBIC_INI = Path(__file__).parents[1] / "alembic.ini"


def run_sql(url: str, statement: str, **parameters: object) -> list[tuple[object, ...]]:
    async def run() -> list[tuple[object, ...]]:
        engine = create_async_engine(url, isolation_level="AUTOCOMMIT")
        try:
            async with engine.connect() as connection:
                result = await connection.execute(text(statement), parameters)
                return [tuple(row) for row in result] if result.returns_rows else []
        finally:
            await engine.dispose()

    return asyncio.run(run())


@contextmanager
def throwaway_database(name: str) -> Iterator[str]:
    admin_url = os.environ["DATABASE_URL"]
    drop = f"DROP DATABASE IF EXISTS {name} WITH (FORCE)"
    run_sql(admin_url, drop)
    run_sql(admin_url, f"CREATE DATABASE {name}")
    yield make_url(admin_url).set(database=name).render_as_string(hide_password=False)
    run_sql(admin_url, drop)
