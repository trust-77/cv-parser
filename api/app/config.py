"""Configuration, read from the environment (variables CV_API_*), validated at startup."""
from functools import lru_cache

from pydantic import Field, SecretStr, field_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_prefix="CV_API_")

    # cv_db, as cv_api_user (role cv_api: SELECT only, no raw_text / raw_llm_output — ADR-015)
    db_host: str = "db"
    db_port: int = 5432
    db_name: str = "cv_db"
    db_user: str = "cv_api_user"
    db_password: SecretStr
    db_pool_max_size: int = Field(default=5, ge=1, le=20)
    statement_timeout_ms: int = Field(default=5000, ge=100)

    # the CV folders (inbox/ processed/ failed/): deleting a document also deletes its PDF (ADR-038)
    data_dir: str = "/data/cvs"

    # shared secret expected in the X-API-Key header (ADR-030)
    key: SecretStr

    @field_validator("key")
    @classmethod
    def key_is_strong(cls, v: SecretStr) -> SecretStr:
        # refuse to start with the placeholder of .env.example or a guessable key
        if len(v.get_secret_value()) < 32:
            raise ValueError("CV_API_KEY must be at least 32 characters (openssl rand -hex 24)")
        return v

    def conninfo(self) -> str:
        from psycopg.conninfo import make_conninfo
        # read-only and consistent snapshot are enforced by the SERVER for every transaction,
        # not only by the code: an accidental write fails (ADR-029)
        options = (f"-c default_transaction_read_only=on "
                   f"-c default_transaction_isolation=repeatable\\ read "
                   f"-c statement_timeout={self.statement_timeout_ms}")
        return make_conninfo(host=self.db_host, port=self.db_port, dbname=self.db_name, user=self.db_user,
                             password=self.db_password.get_secret_value(), application_name="cv-api",
                             options=options)


@lru_cache
def get_settings() -> Settings:
    return Settings()
