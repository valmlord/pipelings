import base64
import hashlib
import secrets
from collections.abc import Awaitable, Callable
from dataclasses import dataclass
from urllib.parse import parse_qsl, urlencode, urlsplit

import httpx2
from fastapi.testclient import TestClient

from app.main import create_app

PUBLIC_URL = "https://testserver"
CLIENT_ID = "test-client-id"
CLIENT_SECRET = "test-client-secret"
SESSION_COOKIE = "__Host-session"
ATTEMPT_COOKIE = f"{SESSION_COOKIE}-sign-in"
TOKEN_URL = "https://github.com/login/oauth/access_token"


@dataclass(frozen=True)
class Email:
    address: str
    primary: bool = True
    verified: bool = True


@dataclass(frozen=True)
class Account:
    id: int = 1001
    emails: tuple[Email, ...] = (Email("ada@example.com"),)
    scope: str = "user:email"


@dataclass(frozen=True)
class Grant:
    challenge: str
    redirect_uri: str
    account: Account


def code_challenge(verifier: str) -> str:
    digest = hashlib.sha256(verifier.encode()).digest()
    return base64.urlsafe_b64encode(digest).rstrip(b"=").decode()


class FakeGitHub:
    def __init__(self) -> None:
        self.account = Account()
        self.token_requests: list[httpx2.Request] = []
        # Runs before the token endpoint; an answer from it replaces the real one.
        self.interrupt: Callable[[httpx2.Request], Awaitable[httpx2.Response | None]] | None = None
        self._grants: dict[str, Grant] = {}
        self._tokens: dict[str, Account] = {}

    def approve(self, location: str) -> str:
        """Play the browser's visit to GitHub and return the callback URL it is sent back to."""
        query = dict(parse_qsl(urlsplit(location).query))
        code = secrets.token_urlsafe(16)
        self._grants[code] = Grant(query["code_challenge"], query["redirect_uri"], self.account)
        return f"{query['redirect_uri']}?{urlencode({'code': code, 'state': query['state']})}"

    async def __call__(self, request: httpx2.Request) -> httpx2.Response:
        url = str(request.url.copy_with(query=None))
        if (request.method, url) == ("POST", TOKEN_URL):
            self.token_requests.append(request)
            if self.interrupt and (answer := await self.interrupt(request)):
                return answer
            return self._exchange(request)
        token = request.headers.get("authorization", "").removeprefix("Bearer ")
        account = self._tokens.get(token)
        if account is None:
            return httpx2.Response(401, json={"message": "Bad credentials"})
        if not request.headers.get("user-agent"):
            return httpx2.Response(403, json={"message": "User-Agent is required"})
        if (request.method, url) == ("GET", "https://api.github.com/user"):
            return httpx2.Response(200, json={"id": account.id, "login": "ada"})
        if (request.method, url) == ("GET", "https://api.github.com/user/emails"):
            emails = [
                {"email": email.address, "primary": email.primary, "verified": email.verified}
                for email in account.emails
            ]
            return httpx2.Response(200, json=emails)
        return httpx2.Response(404, json={"message": "Not Found"})

    def _exchange(self, request: httpx2.Request) -> httpx2.Response:
        form = dict(parse_qsl(request.content.decode()))
        grant = self._grants.pop(form.get("code", ""), None)
        if (form.get("client_id"), form.get("client_secret")) != (CLIENT_ID, CLIENT_SECRET):
            return self._refuse("incorrect_client_credentials")
        if grant and form.get("redirect_uri") != grant.redirect_uri:
            return self._refuse("redirect_uri_mismatch")
        if not grant or code_challenge(form.get("code_verifier", "")) != grant.challenge:
            return self._refuse("bad_verification_code")
        token = secrets.token_urlsafe(16)
        self._tokens[token] = grant.account
        answer = {"access_token": token, "scope": grant.account.scope, "token_type": "bearer"}
        cookie = {"set-cookie": "_gh_sess=someone; Path=/"}
        if request.headers.get("accept") != "application/json":
            return httpx2.Response(200, text=urlencode(answer), headers=cookie)
        return httpx2.Response(200, json=answer, headers=cookie)

    def _refuse(self, error: str) -> httpx2.Response:
        # GitHub reports a refused exchange with status 200.
        return httpx2.Response(200, json={"error": error})


def open_client(github: FakeGitHub) -> TestClient:
    app = create_app(github_transport=httpx2.MockTransport(github))
    return TestClient(app, base_url=PUBLIC_URL, follow_redirects=False)


def begin_sign_in(client: TestClient, github: FakeGitHub, return_to: str = "/") -> str:
    start = client.get("/api/auth/github/start", params={"return_to": return_to})
    assert start.status_code == 303
    return github.approve(start.headers["location"])


def sign_in(client: TestClient, github: FakeGitHub) -> str:
    """Sign in and return the session token, leaving the client's cookie jar empty."""
    response = client.get(begin_sign_in(client, github))
    assert response.status_code == 303
    token = client.cookies[SESSION_COOKIE]
    client.cookies.clear()
    return token
