from typing import Self

from pydantic import Field, HttpUrl, SecretStr, field_validator, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

DATABASE_URL_PREFIX = "postgresql+asyncpg://"
# Every other host counts as production: it is read from PUBLIC_URL, so it cannot be mis-declared.
DEVELOPMENT_HOSTS = frozenset({"127.0.0.1", "localhost"})
# Browsers keep such a cookie only if it is Secure, has Path=/ and names no Domain.
HOST_COOKIE_PREFIX = "__Host-"


class DatabaseSettings(BaseSettings):
    """All the migrations need, so that they run without the application's secrets."""

    # Without this a validation error prints the URL, password included.
    model_config = SettingsConfigDict(hide_input_in_errors=True)

    database_url: SecretStr

    @field_validator("database_url")
    @classmethod
    def require_asyncpg(cls, url: SecretStr) -> SecretStr:
        if not url.get_secret_value().startswith(DATABASE_URL_PREFIX):
            raise ValueError(f"DATABASE_URL must start with {DATABASE_URL_PREFIX}")
        return url


class Settings(DatabaseSettings):
    public_url: HttpUrl
    github_client_id: str = Field(min_length=1)
    github_client_secret: SecretStr = Field(min_length=1)
    session_cookie_name: str = Field(f"{HOST_COOKIE_PREFIX}session", pattern=r"^[A-Za-z0-9_-]+$")
    cookie_secure: bool = True

    @field_validator("public_url")
    @classmethod
    def require_bare_origin(cls, url: HttpUrl) -> HttpUrl:
        extras = (url.username, url.password, url.query, url.fragment)
        if url.path != "/" or any(extra is not None for extra in extras):
            raise ValueError("PUBLIC_URL must be a scheme and a host, with an optional port")
        return url

    @model_validator(mode="after")
    def require_safe_cookies(self) -> Self:
        has_host_prefix = self.session_cookie_name.startswith(HOST_COOKIE_PREFIX)
        is_production = self.public_url.host not in DEVELOPMENT_HOSTS
        if is_production and not (self.public_url.scheme == "https" and has_host_prefix):
            raise ValueError(
                f"A public PUBLIC_URL needs https and a {HOST_COOKIE_PREFIX} SESSION_COOKIE_NAME"
            )
        if has_host_prefix and not self.cookie_secure:
            raise ValueError(f"A {HOST_COOKIE_PREFIX} cookie needs COOKIE_SECURE=true")
        return self

    @property
    def public_origin(self) -> str:
        return str(self.public_url).rstrip("/")

    @property
    def sign_in_cookie_name(self) -> str:
        return f"{self.session_cookie_name}-sign-in"
