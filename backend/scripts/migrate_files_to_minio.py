"""Copy and verify existing private files; never delete local originals."""
import hashlib
from pathlib import Path

from sqlalchemy import select
from app import models as m
from app import storage
from app.config import settings
from app.database import SessionLocal


def main():
    client = storage.minio_client()
    if not client.bucket_exists(settings.minio_bucket):
        client.make_bucket(settings.minio_bucket)
    with SessionLocal() as db:
        files = list(db.scalars(select(m.File)))
    for file in files:
        path = storage.local_path(file.object_key)
        if not path.is_file() or path.stat().st_size != file.size:
            raise RuntimeError(f"Local file unavailable: {file.id}")
        if hashlib.sha256(path.read_bytes()).hexdigest() != file.sha256:
            raise RuntimeError(f"Local checksum mismatch: {file.id}")
        client.fput_object(settings.minio_bucket, file.object_key, str(path), content_type=file.mime)
        response = client.get_object(settings.minio_bucket, file.object_key)
        try:
            digest = hashlib.sha256()
            size = 0
            for chunk in response.stream(1024 * 1024):
                digest.update(chunk)
                size += len(chunk)
            if size != file.size or digest.hexdigest() != file.sha256:
                raise RuntimeError(f"Remote checksum mismatch: {file.id}")
        finally:
            response.close()
            response.release_conn()
    print(f"Verified {len(files)} files. Local originals retained.")


if __name__ == "__main__":
    main()
