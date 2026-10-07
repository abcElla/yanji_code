"""Prepare local development credentials and MinIO launch scripts without logging secrets."""
import json
from pathlib import Path
import secrets
import shutil
from app.config import BACKEND_ROOT


def main():
    root = Path("D:/work/minio")
    root.mkdir(parents=True, exist_ok=True)
    (root / "data").mkdir(exist_ok=True)
    credentials = root / "credentials.json"
    if credentials.exists():
        values = json.loads(credentials.read_text(encoding="utf-8"))
    else:
        values = {"access_key": "yanji-local-" + secrets.token_hex(6),
                  "secret_key": secrets.token_urlsafe(36)}
        credentials.write_text(json.dumps(values), encoding="utf-8")
    env = BACKEND_ROOT / ".env"
    text = env.read_text(encoding="utf-8") if env.exists() else ""
    replacements = {
        "MINIO_ENDPOINT": "127.0.0.1:9000", "MINIO_BUCKET": "yanji-files",
        "MINIO_SECURE": "false", "MINIO_ACCESS_KEY": values["access_key"],
        "MINIO_SECRET_KEY": values["secret_key"],
    }
    lines = [line for line in text.splitlines()
             if line.split("=", 1)[0].strip() not in replacements]
    lines += [f"{key}={value}" for key, value in replacements.items()]
    env.write_text("\n".join(lines) + "\n", encoding="utf-8")
    for name in ("start-minio.ps1", "stop-minio.ps1"):
        shutil.copyfile(BACKEND_ROOT / "scripts" / name, root / name)
    print("Local MinIO configuration prepared. Secrets were not printed. Storage backend unchanged.")


if __name__ == "__main__":
    main()
