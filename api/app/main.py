from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

from fastapi import FastAPI
from sqlalchemy.ext.asyncio import create_async_engine

from app import health
from app.settings import Settings


def create_app() -> FastAPI:
    engine = create_async_engine(Settings().database_url.get_secret_value(), pool_pre_ping=True)

    @asynccontextmanager
    async def lifespan(_: FastAPI) -> AsyncIterator[None]:
        yield
        await engine.dispose()

    app = FastAPI(title="Pipelings API", openapi_url=None, lifespan=lifespan)
    app.state.engine = engine
    app.include_router(health.router)
    return app
