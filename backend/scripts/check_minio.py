"""Check private storage with a synthetic upload/download, then remove it."""
import tempfile
import uuid
from pathlib import Path
from app import storage
from app.config import settings


def main():
    if settings.storage_backend != "minio":
        raise SystemExit("Set STORAGE_BACKEND=minio before checking MinIO.")
    key = "checks/" + uuid.uuid4().hex
    payload = b"yanji-minio-connectivity-check"
    try:
        with tempfile.TemporaryDirectory(prefix="yanji-minio-check-") as directory:
            path = Path(directory) / "test"
            path.write_bytes(payload)
            storage.put_file(key, path, "application/octet-stream")
            with storage.materialize(key) as downloaded:
                if downloaded.read_bytes() != payload:
                    raise RuntimeError("Downloaded bytes do not match")
        print("MinIO upload/download verified.")
    finally:
        storage.remove_file(key)


if __name__ == "__main__":
    main()
