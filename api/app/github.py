import asyncio
import logging
from dataclasses import dataclass
from http import HTTPStatus
from urllib.parse import urlencode

import httpx2
from pydantic import BaseModel, SecretStr, TypeAdapter, ValidationError

from app.settings import Settings
from app.sign_in_errors import GitHubUnavailableError, NoUsableEmailError, SignInNotAcceptedError

AUTHORIZE_URL = "https://github.com/login/oauth/authorize"
TOKEN_URL = "https://github.com/login/oauth/access_token"
USER_URL = "https://api.github.com/user"
EMAILS_URL = "https://api.github.com/user/emails"
EMAILS_PER_PAGE = 100  # The largest page GitHub serves.
API_VERSION = "2026-03-10"
USER_AGENT = "pipelings"  # GitHub rejects API requests that name no client.
REQUESTED_SCOPE = "user:email"
SCOPES_THAT_READ_EMAILS = frozenset({REQUESTED_SCOPE, "user"})
NOREPLY_EMAIL_SUFFIX = "@users.noreply.github.com"
CALLBACK_PATH = "/api/auth/github/callback"
GITHUB_TIMEOUT_SECONDS: float = 10

logger = logging.getLogger(__name__)


@dataclass(frozen=True)
class GitHubAccount:
    id: int
    email: str


class TokenAnswer(BaseModel):
    access_token: SecretStr | None = None
    scope: str = ""
    error: str | None = None


class UserAnswer(BaseModel):
    id: int


class EmailAnswer(BaseModel):
    email: str
    primary: bool
    verified: bool


EMAIL_ANSWERS = TypeAdapter(list[EmailAnswer])


def redirect_uri(settings: Settings) -> str:
    return f"{settings.public_origin}{CALLBACK_PATH}"


def authorize_url(settings: Settings, state: str, code_challenge: str) -> str:
    query = urlencode(
        {
            "client_id": settings.github_client_id,
            "redirect_uri": redirect_uri(settings),
            "scope": REQUESTED_SCOPE,
            "state": state,
            "code_challenge": code_challenge,
            "code_challenge_method": "S256",
        }
    )
    return f"{AUTHORIZE_URL}?{query}"


async def fetch_account(
    settings: Settings,
    transport: httpx2.AsyncBaseTransport | None,
    code: str,
    code_verifier: str,
) -> GitHubAccount:
    try:
        async with asyncio.timeout(GITHUB_TIMEOUT_SECONDS):
            # One client per sign-in: a shared one would send one person's GitHub cookies
            # along with the next person's exchange.
            async with httpx2.AsyncClient(transport=transport) as client:
                token = await exchange_code(client, settings, code, code_verifier)
                return await read_account(client, token)
    except (httpx2.HTTPError, TimeoutError, ValidationError) as failure:
        # The type only: a validation error holds the raw answer, token included.
        logger.warning("GitHub could not complete the sign-in: %s", type(failure).__name__)
        raise GitHubUnavailableError from None


async def exchange_code(
    client: httpx2.AsyncClient, settings: Settings, code: str, code_verifier: str
) -> SecretStr:
    response = await client.post(
        TOKEN_URL,
        data={
            "client_id": settings.github_client_id,
            "client_secret": settings.github_client_secret.get_secret_value(),
            "code": code,
            "redirect_uri": redirect_uri(settings),
            "code_verifier": code_verifier,
        },
        headers={"Accept": "application/json"},
    )
    # GitHub reports a refusal in the body, whatever the status.
    answer = TokenAnswer.model_validate_json(response.content)
    if answer.error == "unverified_user_email":
        raise NoUsableEmailError
    if answer.error is not None:
        # Logged so that a fault of ours, such as a wrong client secret, is visible.
        logger.warning("GitHub refused the code exchange: %r", answer.error)
        raise SignInNotAcceptedError
    if answer.access_token is None:
        raise GitHubUnavailableError
    # The user can take scopes away on GitHub's consent page.
    if SCOPES_THAT_READ_EMAILS.isdisjoint(answer.scope.split(",")):
        raise NoUsableEmailError
    return answer.access_token


async def read_account(client: httpx2.AsyncClient, token: SecretStr) -> GitHubAccount:
    user = UserAnswer.model_validate_json(await read_api(client, token, USER_URL))
    emails_url = f"{EMAILS_URL}?per_page={EMAILS_PER_PAGE}"
    emails = EMAIL_ANSWERS.validate_json(await read_api(client, token, emails_url))
    for entry in emails:
        is_noreply = entry.email.lower().endswith(NOREPLY_EMAIL_SUFFIX)
        if entry.primary and entry.verified and not is_noreply:
            return GitHubAccount(user.id, entry.email)
    raise NoUsableEmailError


async def read_api(client: httpx2.AsyncClient, token: SecretStr, url: str) -> bytes:
    response = await client.get(
        url,
        headers={
            "Authorization": f"Bearer {token.get_secret_value()}",
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": API_VERSION,
            "User-Agent": USER_AGENT,
        },
    )
    if response.status_code != HTTPStatus.OK:
        logger.warning("GitHub's API answered %d", response.status_code)
        raise GitHubUnavailableError
    return response.content
