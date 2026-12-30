from collections.abc import AsyncIterator
from typing import Annotated

from fastapi import Depends, Request
from sqlalchemy.ext.asyncio import AsyncSession


async def open_transaction(request: Request) -> AsyncIterator[AsyncSession]:
    async with request.app.state.database_sessions.begin() as database:
        yield database


# "function" commits before the response is sent; the default scope commits after it.
Database = Annotated[AsyncSession, Depends(open_transaction, scope="function")]
