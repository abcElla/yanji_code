from pathlib import Path
import pytest
from app import storage
from app.config import settings


class FakeMinio:
    def __init__(self):
        self.objects = {}
        self.downloads = []

    def fput_object(self, bucket, key, path, content_type):
        self.objects[(bucket, key)] = Path(path).read_bytes()

    def fget_object(self, bucket, key, path):
        Path(path).write_bytes(self.objects[(bucket, key)])
        self.downloads.append(Path(path))

    def remove_object(self, bucket, key):
        self.objects.pop((bucket, key), None)


def test_minio_roundtrip_cleanup_and_failure(tmp_path, monkeypatch):
    client = FakeMinio()
    monkeypatch.setattr(settings, "storage_backend", "minio")
    monkeypatch.setattr(storage, "minio_client", lambda: client)
    original = tmp_path / "input.pdf"
    original.write_bytes(b"%PDF-1.4 test")
    storage.put_file("ab/test", original, "application/pdf")
    with storage.materialize("ab/test") as downloaded:
        assert downloaded.read_bytes() == original.read_bytes()
    assert not downloaded.exists()
    with pytest.raises(RuntimeError):
        with storage.materialize("ab/test") as downloaded:
            raise RuntimeError("Parsing failed")
    assert not downloaded.exists()
    storage.remove_file("ab/test")
    with pytest.raises(storage.StorageError):
        with storage.materialize("ab/test"):
            pass
    with pytest.raises(storage.StorageError):
        storage.put_file("../outside", original, "application/pdf")
