"""Private object storage shared by the API and file worker."""
from contextlib import contextmanager
from pathlib import Path
import tempfile

from app.config import settings


class StorageError(Exception):
    pass


def local_path(key: str) -> Path:
    root = Path(settings.storage_root).resolve()
    path = (root / key).resolve()
    if not key or not path.is_relative_to(root) or path == root:
        raise StorageError("Invalid object key")
    return path


def minio_client():
    if not settings.minio_access_key or not settings.minio_secret_key:
        raise StorageError("MinIO credentials are not configured")
    try:
        from minio import Minio
        import urllib3
        return Minio(
            settings.minio_endpoint,
            access_key=settings.minio_access_key.get_secret_value(),
            secret_key=settings.minio_secret_key.get_secret_value(),
            secure=settings.minio_secure,
            http_client=urllib3.PoolManager(
                timeout=urllib3.Timeout(connect=5, read=30), retries=False),
        )
    except Exception:
        raise StorageError("MinIO client configuration is invalid") from None


def put_file(key: str, path: Path, mime: str):
    local_path(key)  # Validate keys for both backends.
    try:
        if settings.storage_backend == "minio":
            minio_client().fput_object(settings.minio_bucket, key, str(path), content_type=mime)
        else:
            import shutil
            target = local_path(key)
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(path, target)
    except Exception:
        raise StorageError("File upload failed") from None


def remove_file(key: str):
    local_path(key)
    try:
        if settings.storage_backend == "minio":
            minio_client().remove_object(settings.minio_bucket, key)
        else:
            local_path(key).unlink(missing_ok=True)
    except Exception:
        raise StorageError("File removal failed") from None


@contextmanager
def materialize(key: str):
    """Yield a local path; downloaded MinIO files exist only during this context."""
    path = local_path(key)
    if settings.storage_backend == "local":
        if not path.is_file():
            raise StorageError("File is unavailable")
        yield path
        return
    with tempfile.TemporaryDirectory(prefix="yanji-object-") as directory:
        path = Path(directory) / "object"
        try:
            minio_client().fget_object(settings.minio_bucket, key, str(path))
        except Exception:
            raise StorageError("File download failed") from None
        yield path
