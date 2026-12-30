import asyncio
import logging
from http import HTTPStatus

from fastapi import APIRouter, HTTPException, Request
from sqlalchemy import text
from sqlalchemy.exc import SQLAlchemyError
from sqlalchemy.ext.asyncio import AsyncEngine

DATABASE_CHECK_TIMEOUT_SECONDS = 2

logger = logging.getLogger(__name__)
router = APIRouter()


@router.get("/api/health")
async def health(request: Request) -> dict[str, str]:
    engine: AsyncEngine = request.app.state.engine
    try:
        async with asyncio.timeout(DATABASE_CHECK_TIMEOUT_SECONDS), engine.connect() as connection:
            await connection.execute(text("SELECT 1"))
    # SQLAlchemy does not wrap asyncpg's connection failures: they arrive as OSError.
    except (OSError, SQLAlchemyError) as error:
        logger.warning("The database check failed: %r", error)
        raise HTTPException(HTTPStatus.SERVICE_UNAVAILABLE, "database unavailable") from error
    return {"status": "ok"}
