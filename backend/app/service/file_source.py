import hashlib
import json
import os
import tempfile
import uuid
import zipfile
from datetime import timedelta
from pathlib import Path

from fastapi import UploadFile
from sqlalchemy.exc import IntegrityError

from app import models as m
from app import storage
from app.errors import AppError, not_found
from app.service.common import Service, object_data
from app.service.pagination import decode_cursor, encode_cursor


MIMES = {
    ".pdf": "application/pdf",
    ".docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
    ".png": "image/png",
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
}


class FileSourceService(Service):
    def _lab_member(self, lab_id):
        lab = self.repo.get(m.Lab, lab_id)
        member = self.repo.one(m.Membership, m.Membership.lab_id == lab_id, m.Membership.user_id == self.actor.id, m.Membership.active.is_(True))
        return bool(lab and lab.status == "active" and member)

    def _can_see(self, lab_id, owner_id, visibility):
        if not self._lab_member(lab_id):
            return False
        if owner_id == self.actor.id:
            return True
        if visibility == "lab":
            return True
        if visibility == "mentors":
            try:
                self.access_student_in_lab(owner_id, lab_id, mentor_only=True)
                return True
            except AppError:
                pass
        return False

    def _file(self, file_id):
        file = self.repo.get(m.File, file_id)
        if not file or not self._lab_member(file.lab_id):
            not_found()
        if file.owner_id != self.actor.id:
            papers = self.repo.many(m.Paper, m.Paper.file_id == file.id, m.Paper.revoked_at.is_(None))
            if not any(self._can_see(p.lab_id, p.owner_id, p.visibility) for p in papers):
                not_found()
        return file

    def file_data(self, file):
        return object_data(file, ["id", "lab_id", "owner_id", "client_upload_id", "purpose", "sha256", "size", "mime", "upload_status", "scan_status", "created_at"])

    def get_file(self, file_id):
        return self.file_data(self._file(file_id))

    def download(self, file_id):
        file = self._file(file_id)
        return file.object_key, file.mime

    def upload(self, upload: UploadFile, purpose: str, lab_id: str, client_upload_id: str, key: str):
        if not self._lab_member(lab_id):
            raise AppError(403, "FORBIDDEN", "无权访问实验室")
        if purpose not in {"paper", "experiment", "report"}:
            raise AppError(422, "VALIDATION_ERROR", "purpose 无效")
        if not key or len(key) > 100:
            raise AppError(422, "VALIDATION_ERROR", "Idempotency-Key 必填，最多100字符")
        extension = Path(upload.filename or "").suffix.lower()
        allowed = {"paper": {".pdf", ".docx"}, "experiment": {".png", ".jpg", ".jpeg"}, "report": {".pdf", ".docx"}}[purpose]
        if extension not in allowed or upload.content_type != MIMES[extension]:
            raise AppError(415, "UNSUPPORTED_FILE_TYPE", "文件扩展名或 MIME 不支持")
        max_bytes = 10 * 1024 * 1024 if purpose == "experiment" else 20 * 1024 * 1024
        fd, temp_name = tempfile.mkstemp(prefix="yanji-upload-")
        temp = Path(temp_name)
        object_path = None
        committed = False
        try:
            digest = hashlib.sha256()
            size = 0
            first = b""
            with os.fdopen(fd, "wb") as target:
                while chunk := upload.file.read(1024 * 1024):
                    size += len(chunk)
                    if size > max_bytes:
                        raise AppError(413, "FILE_TOO_LARGE", "文件超出大小限制")
                    if not first:
                        first = chunk[:16]
                    digest.update(chunk)
                    target.write(chunk)
            if size == 0:
                raise AppError(422, "VALIDATION_ERROR", "文件不能为空")
            valid = first.startswith(b"%PDF-") if extension == ".pdf" else first.startswith(b"\x89PNG\r\n\x1a\n") if extension == ".png" else first.startswith(b"\xff\xd8\xff") if extension in {".jpg", ".jpeg"} else False
            if extension == ".docx":
                try:
                    with zipfile.ZipFile(temp) as archive:
                        names = set(archive.namelist())
                        valid = "[Content_Types].xml" in names and "word/document.xml" in names and len(names) <= 10000
                except (zipfile.BadZipFile, OSError):
                    valid = False
            if not valid:
                raise AppError(415, "UNSUPPORTED_FILE_TYPE", "文件内容与类型不符")
            body_hash = hashlib.sha256(f"{lab_id}:{client_upload_id}:{purpose}:{digest.hexdigest()}".encode()).hexdigest()
            record = self.repo.one(m.IdempotencyRecord, m.IdempotencyRecord.actor_id == self.actor.id, m.IdempotencyRecord.method == "POST", m.IdempotencyRecord.path == "/api/v1/files", m.IdempotencyRecord.key == key)
            if record and record.body_hash != body_hash:
                raise AppError(409, "IDEMPOTENCY_CONFLICT", "同一幂等键对应不同请求")
            previous = self.repo.one(m.File, m.File.owner_id == self.actor.id, m.File.lab_id == lab_id, m.File.client_upload_id == client_upload_id)
            if previous:
                if previous.sha256 != digest.hexdigest() or previous.purpose != purpose:
                    raise AppError(409, "IDEMPOTENCY_CONFLICT", "上传标识已用于其他文件")
                result = {"file_id": previous.id, "upload_status": previous.upload_status, "scan_status": previous.scan_status}
            else:
                object_key = f"{uuid.uuid4().hex[:2]}/{uuid.uuid4().hex}"
                storage.put_file(object_key, temp, MIMES[extension])
                object_path = object_key
                file = self.repo.add(m.File(lab_id=lab_id, owner_id=self.actor.id, client_upload_id=client_upload_id, purpose=purpose, object_key=object_key, sha256=digest.hexdigest(), size=size, mime=MIMES[extension], upload_status="uploaded", scan_status="skipped"))
                result = {"file_id": file.id, "upload_status": file.upload_status, "scan_status": file.scan_status}
            if not record:
                self.repo.add(m.IdempotencyRecord(actor_id=self.actor.id, method="POST", path="/api/v1/files", key=key, body_hash=body_hash, response=result, expires_at=m.now() + timedelta(days=7)))
            self.db.commit()
            committed = True
            return result
        except IntegrityError:
            self.db.rollback()
            raise AppError(409, "IDEMPOTENCY_CONFLICT", "并发上传冲突，请使用原上传标识重试") from None
        except storage.StorageError:
            self.db.rollback()
            raise AppError(503, "STORAGE_UNAVAILABLE", "文件存储服务暂不可用，请检查 MinIO 配置", retryable=True) from None
        except Exception:
            self.db.rollback()
            raise
        finally:
            temp.unlink(missing_ok=True)
            if object_path and not committed:
                try:
                    storage.remove_file(object_path)
                except storage.StorageError:
                    pass  # Preserve the original transaction error.

    def paper(self, paper_id, *, owner_only=False):
        paper = self.repo.get(m.Paper, paper_id)
        if not paper or paper.revoked_at or not self._can_see(paper.lab_id, paper.owner_id, paper.visibility) or (owner_only and paper.owner_id != self.actor.id):
            not_found()
        return paper

    def paper_data(self, paper):
        return object_data(paper, ["id", "lab_id", "owner_id", "title", "authors", "publication_year", "doi", "file_id", "visibility", "ingest_status", "ingest_error_code", "source_id", "version", "created_at"])

    def create_paper(self, body):
        file = self._file(str(body.file_id))
        if file.owner_id != self.actor.id or file.purpose != "paper":
            raise AppError(403, "FORBIDDEN", "只能导入本人上传的文献文件")
        if not body.title.strip():
            raise AppError(422, "VALIDATION_ERROR", "title 不能为空")
        existing = self.repo.one(m.Paper, m.Paper.file_id == file.id, m.Paper.revoked_at.is_(None))
        if existing:
            raise AppError(409, "PAPER_EXISTS", "文件已有文献记录")
        paper = self.repo.add(m.Paper(lab_id=file.lab_id, owner_id=self.actor.id, title=body.title.strip(), file_id=file.id, visibility=body.visibility, ingest_status="queued", version=1))
        event = self.repo.add(m.OutboxEvent(event_type="paper.ingest_requested", payload={"paper_id": paper.id, "file_id": file.id, "revision": 1}))
        self.db.commit()
        return {"paper_id": paper.id, "ingest_status": paper.ingest_status, "ingest_job_id": event.id}

    def list_papers(self, keyword, task_id, cursor, limit):
        at, after_id = decode_cursor(cursor)
        member_labs = [x.lab_id for x in self.repo.many(m.Membership, m.Membership.user_id == self.actor.id, m.Membership.active.is_(True)) if self.repo.get(m.Lab, x.lab_id).status == "active"]
        if not member_labs:
            return [], None
        rows = self.repo.list_papers(member_labs, self.actor.id, keyword, task_id, at, after_id, limit + 1)
        items = rows[:limit]
        return [self.paper_data(x) for x in items], encode_cursor(items[-1].created_at, items[-1].id) if len(rows) > limit else None

    def delete_paper(self, paper_id, expected):
        paper = self.paper(paper_id, owner_only=True)
        self.version(paper, expected)
        paper.revoked_at = m.now()
        paper.version += 1
        if paper.source_id:
            source = self.repo.get(m.Source, paper.source_id)
            if source:
                source.revoked_at = paper.revoked_at
        self.repo.add(m.OutboxEvent(event_type="paper.revoked", payload={"paper_id": paper.id, "source_id": paper.source_id}))
        self.db.commit()
        return {"revoked_at": paper.revoked_at}

    def reingest(self, paper_id, expected):
        paper = self.paper(paper_id, owner_only=True)
        self.version(paper, expected)
        if paper.ingest_status in {"queued", "parsing", "indexing"}:
            raise AppError(409, "INGEST_IN_PROGRESS", "文献仍在解析中")
        paper.version += 1
        paper.ingest_status = "queued"
        paper.ingest_error_code = None
        source = self.repo.get(m.Source, paper.source_id) if paper.source_id else None
        revision = source.active_revision + 1 if source else 1
        event = self.repo.add(m.OutboxEvent(event_type="paper.ingest_requested", payload={"paper_id": paper.id, "file_id": paper.file_id, "revision": revision}))
        self.db.commit()
        return {"ingest_job_id": event.id, "ingest_status": paper.ingest_status, "version": paper.version}

    def source_detail(self, source_id, revision, locator):
        source = self.repo.get(m.Source, source_id)
        if not source or source.revoked_at or not self._can_see(source.lab_id, source.owner_id, source.visibility):
            not_found()
        if source.kind == "paper":
            paper = self.repo.get(m.Paper, source.entity_id)
            if not paper or paper.revoked_at or not self._can_see(paper.lab_id, paper.owner_id, paper.visibility):
                not_found()
            title = paper.title
        else:
            title = source.kind
        number = revision or source.active_revision
        if number > source.active_revision or number < 1:
            not_found()
        item = self.repo.one(m.SourceRevision, m.SourceRevision.source_id == source.id, m.SourceRevision.revision == number)
        if not item:
            not_found()
        position = None
        if locator:
            try:
                position = json.loads(locator)
            except (ValueError, TypeError):
                raise AppError(422, "VALIDATION_ERROR", "locator 必须是 JSON 对象") from None
            if not isinstance(position, dict) or position.get("kind") != item.locator_scheme:
                raise AppError(422, "VALIDATION_ERROR", "locator 与来源类型不符")
        excerpt = item.text_snapshot or ""
        if position and item.locator_scheme == "record_field":
            from app.service.record_sources import record_excerpt
            excerpt = record_excerpt(item, position)
        return {"id": source.id, "kind": source.kind, "title": title, "revision": number, "excerpt": excerpt[:1000], "locator": position, "locator_scheme": item.locator_scheme, "file_id": item.file_id, "content_hash": item.content_hash}
