from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

import httpx2
from fastapi import Depends, FastAPI
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from app import auth, health
from app.settings import Settings


def create_app(github_transport: httpx2.AsyncBaseTransport | None = None) -> FastAPI:
    settings = Settings()
    # Hidden parameters keep emails and token hashes out of logged SQL errors.
    engine = create_async_engine(
        settings.database_url.get_secret_value(), pool_pre_ping=True, hide_parameters=True
    )

    @asynccontextmanager
    async def lifespan(_: FastAPI) -> AsyncIterator[None]:
        yield
        await engine.dispose()

    app = FastAPI(
        title="Pipelings API",
        openapi_url=None,
        lifespan=lifespan,
        # App-wide, so that a new route cannot be added without the check.
        dependencies=[Depends(auth.require_same_origin)],
    )
    app.state.engine = engine
    app.state.settings = settings
    app.state.database_sessions = async_sessionmaker(engine, expire_on_commit=False)
    app.state.github_transport = github_transport
    app.include_router(health.router)
    app.include_router(auth.router)
    return app
