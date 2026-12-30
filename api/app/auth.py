import base64
import hashlib
import logging
import secrets
from dataclasses import dataclass
from http import HTTPStatus
from typing import Annotated
from urllib.parse import quote, unquote

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from fastapi.responses import JSONResponse, RedirectResponse
from pydantic import StringConstraints, TypeAdapter, ValidationError
from sqlalchemy import insert, select
from sqlalchemy.dialects.postgresql import insert as postgresql_insert
from sqlalchemy.exc import SQLAlchemyError
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

from app.database import Database
from app.github import CALLBACK_PATH, GitHubAccount, authorize_url, fetch_account
from app.models import GitHubIdentity, User
from app.sessions import (
    SESSION_LIFETIME,
    end_all_sessions,
    end_session,
    find_user,
    start_session,
)
from app.settings import Settings
from app.sign_in_errors import (
    AttemptInvalidError,
    EmailTakenError,
    SignInCancelledError,
    SignInNotAcceptedError,
    SignInRefusedError,
)

SIGN_IN_ATTEMPT_SECONDS = 600
SECRET_BYTES = 32
SAFE_METHODS = frozenset({"GET", "HEAD", "OPTIONS"})
NOT_SIGNED_IN = "Not signed in."
CROSS_ORIGIN = "Cross-origin requests are not allowed."
DATABASE_FAILED = "The sign-in failed on our side. Try again."

# A path on this site: one leading "/", not followed by another "/", and no backslash, space,
# control or non-ASCII character, any of which could turn it into an address elsewhere.
ReturnPath = Annotated[
    str,
    StringConstraints(
        max_length=512,
        pattern=r"^/([\x21-\x2e\x30-\x5b\x5d-\x7e][\x21-\x5b\x5d-\x7e]*)?$",
    ),
]
RETURN_PATH: TypeAdapter[str] = TypeAdapter(ReturnPath)

logger = logging.getLogger(__name__)
router = APIRouter()


@dataclass(frozen=True)
class SignInAttempt:
    state: str
    code_verifier: str
    return_path: str


def require_same_origin(request: Request) -> None:
    """Refuse a request that could change state on behalf of another site."""
    if request.method in SAFE_METHODS:
        return
    settings: Settings = request.app.state.settings
    fetch_site = request.headers.get("sec-fetch-site")
    if fetch_site is None:
        is_same_origin = request.headers.get("origin") == settings.public_origin
    else:
        is_same_origin = fetch_site == "same-origin"
    if not is_same_origin:
        raise HTTPException(HTTPStatus.FORBIDDEN, CROSS_ORIGIN)


async def require_user(request: Request, database: Database) -> User:
    settings: Settings = request.app.state.settings
    token = request.cookies.get(settings.session_cookie_name)
    user = await find_user(database, token) if token else None
    if user is None:
        raise HTTPException(HTTPStatus.UNAUTHORIZED, NOT_SIGNED_IN)
    return user


SignedInUser = Annotated[User, Depends(require_user)]


def set_cookie(response: Response, settings: Settings, name: str, value: str, max_age: int) -> None:
    response.set_cookie(
        name,
        value,
        max_age=max_age,
        httponly=True,
        samesite="lax",
        secure=settings.cookie_secure,
    )


def clear_cookie(response: Response, settings: Settings, name: str) -> None:
    # Browsers reject a __Host- deletion that lacks the flags the cookie needs.
    response.delete_cookie(name, httponly=True, samesite="lax", secure=settings.cookie_secure)


def read_attempt(cookie: str | None) -> SignInAttempt:
    # The quoted path keeps its dots, so only the first two separate the parts.
    parts = (cookie or "").split(".", 2)
    if len(parts) != 3 or not all(parts):
        raise AttemptInvalidError
    state, code_verifier, quoted_path = parts
    # Checked again: without the __Host- prefix another host can plant this cookie.
    try:
        return_path = RETURN_PATH.validate_python(unquote(quoted_path))
    except ValidationError:
        raise AttemptInvalidError from None
    return SignInAttempt(state, code_verifier, return_path)


def accept_return(
    cookie: str | None, code: str | None, state: str | None, error: str | None
) -> tuple[SignInAttempt, str]:
    """Match what GitHub sent back to the attempt this browser started."""
    attempt = read_attempt(cookie)
    # Bytes: compare_digest raises on non-ASCII text, and the query is anyone's to write.
    if state is None or not secrets.compare_digest(state.encode(), attempt.state.encode()):
        raise AttemptInvalidError
    if error == "access_denied":
        raise SignInCancelledError
    if error is not None or not code:
        raise SignInNotAcceptedError
    return attempt, code


async def find_or_create_user(database: AsyncSession, account: GitHubAccount) -> int:
    find_owner = select(GitHubIdentity.user_id).where(GitHubIdentity.github_id == account.id)
    owner_id = await database.scalar(find_owner)
    if owner_id is not None:
        return owner_id
    # Waits for a parallel insert of the same email, then returns no row instead of failing.
    user_id: int | None = await database.scalar(
        postgresql_insert(User)
        .values(email=account.email)
        .on_conflict_do_nothing()
        .returning(User.id)
    )
    if user_id is not None:
        await database.execute(insert(GitHubIdentity).values(github_id=account.id, user_id=user_id))
        return user_id
    # A parallel first sign-in of the same person may have taken the email.
    winner_id = await database.scalar(find_owner)
    if winner_id is None:
        raise EmailTakenError
    return winner_id


@router.get("/api/auth/github/start")
async def start(request: Request, return_to: ReturnPath = "/") -> RedirectResponse:
    settings: Settings = request.app.state.settings
    state = secrets.token_urlsafe(SECRET_BYTES)
    code_verifier = secrets.token_urlsafe(SECRET_BYTES)
    digest = hashlib.sha256(code_verifier.encode()).digest()
    code_challenge = base64.urlsafe_b64encode(digest).rstrip(b"=").decode()
    response = RedirectResponse(
        authorize_url(settings, state, code_challenge), HTTPStatus.SEE_OTHER
    )
    attempt = f"{state}.{code_verifier}.{quote(return_to, safe='')}"
    set_cookie(response, settings, settings.sign_in_cookie_name, attempt, SIGN_IN_ATTEMPT_SECONDS)
    return response


@router.get(CALLBACK_PATH)
async def callback(
    request: Request, code: str | None = None, state: str | None = None, error: str | None = None
) -> Response:
    settings: Settings = request.app.state.settings
    sessions: async_sessionmaker[AsyncSession] = request.app.state.database_sessions
    response: Response
    try:
        cookie = request.cookies.get(settings.sign_in_cookie_name)
        attempt, accepted_code = accept_return(cookie, code, state, error)
        account = await fetch_account(
            settings, request.app.state.github_transport, accepted_code, attempt.code_verifier
        )
        # Opened here: no connection is held while GitHub answers, and a failed commit
        # still has to drop the attempt cookie.
        async with sessions.begin() as database:
            token = await start_session(database, await find_or_create_user(database, account))
        response = RedirectResponse(attempt.return_path, HTTPStatus.SEE_OTHER)
        lifetime = int(SESSION_LIFETIME.total_seconds())
        set_cookie(response, settings, settings.session_cookie_name, token, lifetime)
    except SignInRefusedError as refusal:
        response = JSONResponse({"detail": refusal.detail}, refusal.status)
    # SQLAlchemy does not wrap asyncpg's connection failures: they arrive as OSError.
    except (OSError, SQLAlchemyError) as failure:
        logger.error("The sign-in failed in the database: %s", type(failure).__name__)
        response = JSONResponse({"detail": DATABASE_FAILED}, HTTPStatus.SERVICE_UNAVAILABLE)
    clear_cookie(response, settings, settings.sign_in_cookie_name)
    return response


@router.get("/api/me")
async def me(response: Response, user: SignedInUser) -> dict[str, str]:
    response.headers["Cache-Control"] = "no-store"
    return {"email": user.email}


@router.post("/api/auth/logout", status_code=HTTPStatus.NO_CONTENT)
async def logout(request: Request, database: Database) -> Response:
    settings: Settings = request.app.state.settings
    token = request.cookies.get(settings.session_cookie_name)
    if token:
        await end_session(database, token)
    return signed_out(settings)


@router.post("/api/auth/logout-all", status_code=HTTPStatus.NO_CONTENT)
async def logout_all(request: Request, user: SignedInUser, database: Database) -> Response:
    await end_all_sessions(database, user.id)
    return signed_out(request.app.state.settings)


def signed_out(settings: Settings) -> Response:
    response = Response(status_code=HTTPStatus.NO_CONTENT)
    clear_cookie(response, settings, settings.session_cookie_name)
    return response
