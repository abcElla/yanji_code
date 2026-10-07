from pydantic import SecretStr
from pydantic_settings import BaseSettings, SettingsConfigDict
from typing import Literal
from pydantic import Field, field_validator
from pathlib import Path

BACKEND_ROOT = Path(__file__).resolve().parents[1]


class Settings(BaseSettings):
    database_url: str = "sqlite:///./yanji.db"
    mysql_host: str = ""
    mysql_port: int = 3306
    mysql_user: str = ""
    mysql_password: SecretStr | None = None
    mysql_database: str = "yanji"
    session_days: int = 7
    api_contract_version: str = "3.3"
    min_supported_build: int = 1
    latest_build: int = 1
    update_url: str = ""
    storage_root: str = "./private_files"
    storage_backend: Literal["local", "minio"] = "local"
    minio_endpoint: str = "127.0.0.1:9000"
    minio_access_key: SecretStr | None = None
    minio_secret_key: SecretStr | None = None
    minio_bucket: str = "yanji-files"
    minio_secure: bool = False
    internal_service_key: SecretStr | None = None
    agent_model_url: str = ""
    agent_model_name: str = ""
    agent_model_key: SecretStr | None = None
    agent_execution_mode: Literal["internal", "external"] = "internal"
    agent_dispatch_url: str = ""
    agent_receiver_key: SecretStr | None = None
    agent_dispatch_timeout_seconds: float = Field(default=10, gt=0, le=60)
    agent_dispatch_retry_seconds: float = Field(default=30, ge=1, le=300)
    worker_heartbeat_seconds: float = Field(default=5, ge=1, le=30)
    worker_stale_seconds: float = Field(default=60, ge=30, le=300)
    queue_warning_seconds: float = Field(default=300, ge=30)
    worker_poll_seconds: float = 2.0
    model_config = SettingsConfigDict(env_file=str(BACKEND_ROOT / ".env"), extra="ignore")

    @field_validator("storage_root")
    @classmethod
    def resolve_storage(cls, value):
        path = Path(value).expanduser()
        return str(path.resolve() if path.is_absolute() else (BACKEND_ROOT / path).resolve())

    @field_validator("minio_endpoint")
    @classmethod
    def validate_minio_endpoint(cls, value):
        value = value.strip()
        if not value or "://" in value or "/" in value or value.split(":")[0] == "0.0.0.0":
            raise ValueError("MINIO_ENDPOINT must be a reachable host:port, without URL scheme; 0.0.0.0 is only a listen address")
        return value


settings = Settings()
