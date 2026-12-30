from pydantic import SecretStr, field_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

DATABASE_URL_PREFIX = "postgresql+asyncpg://"


class Settings(BaseSettings):
    # Without this a validation error prints the URL, password included.
    model_config = SettingsConfigDict(hide_input_in_errors=True)

    database_url: SecretStr

    @field_validator("database_url")
    @classmethod
    def require_asyncpg(cls, url: SecretStr) -> SecretStr:
        if not url.get_secret_value().startswith(DATABASE_URL_PREFIX):
            raise ValueError(f"DATABASE_URL must start with {DATABASE_URL_PREFIX}")
        return url
