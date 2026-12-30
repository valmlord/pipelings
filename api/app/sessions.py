import hashlib
import secrets
from datetime import timedelta

from sqlalchemy import delete, func, insert, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.models import User, UserSession

SESSION_LIFETIME = timedelta(days=30)
SESSION_TOKEN_BYTES = 32


def hash_token(token: str) -> bytes:
    return hashlib.sha256(token.encode()).digest()


async def start_session(database: AsyncSession, user_id: int) -> str:
    # There is no worker, so a user's expired rows are removed when they next sign in.
    await database.execute(
        delete(UserSession).where(
            UserSession.user_id == user_id, UserSession.expires_at <= func.now()
        )
    )
    token = secrets.token_urlsafe(SESSION_TOKEN_BYTES)
    await database.execute(
        insert(UserSession).values(
            token_hash=hash_token(token),
            user_id=user_id,
            expires_at=func.now() + SESSION_LIFETIME,
        )
    )
    return token


async def find_user(database: AsyncSession, token: str) -> User | None:
    return await database.scalar(
        select(User)
        .join(UserSession, UserSession.user_id == User.id)
        .where(UserSession.token_hash == hash_token(token), UserSession.expires_at > func.now())
    )


async def end_session(database: AsyncSession, token: str) -> None:
    await database.execute(delete(UserSession).where(UserSession.token_hash == hash_token(token)))


async def end_all_sessions(database: AsyncSession, user_id: int) -> None:
    await database.execute(delete(UserSession).where(UserSession.user_id == user_id))
