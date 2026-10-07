"""Explicit live QA: creates synthetic accounts, files and a paper-guide run."""
import argparse
import io
import json
import secrets
import time
import uuid
import zipfile
from pathlib import Path

import httpx


def pdf_bytes():
    text = b"BT /F1 12 Tf 40 700 Td (Synthetic QA paper: compare baseline and proposed method.) Tj ET"
    objects = [b"<< /Type /Catalog /Pages 2 0 R >>", b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
               b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
               b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
               b"<< /Length " + str(len(text)).encode() + b" >>\nstream\n" + text + b"\nendstream"]
    data = b"%PDF-1.4\n"
    offsets = [0]
    for i, obj in enumerate(objects, 1):
        offsets.append(len(data))
        data += f"{i} 0 obj\n".encode() + obj + b"\nendobj\n"
    xref = len(data)
    data += b"xref\n0 6\n0000000000 65535 f \n"
    data += b"".join(f"{offset:010d} 00000 n \n".encode() for offset in offsets[1:])
    return data + f"trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()


def docx_bytes():
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w", zipfile.ZIP_DEFLATED) as archive:
        archive.writestr("[Content_Types].xml", '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>')
        archive.writestr("word/document.xml", '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:r><w:t>Synthetic QA paper: compare baseline and proposed method.</w:t></w:r></w:p></w:body></w:document>')
    return buffer.getvalue()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--run", action="store_true", required=True, help="Confirm creation of synthetic QA resources")
    args = parser.parse_args()
    uid = lambda: str(uuid.uuid4())
    suffix = uuid.uuid4().hex[:8]
    password = secrets.token_hex(6)
    evidence = {"verified_at": time.strftime("%Y-%m-%dT%H:%M:%S%z"), "papers": []}
    with httpx.Client(base_url="http://127.0.0.1:8000", timeout=20) as client:
        def request(method, path, token=None, **kwargs):
            headers = {"Idempotency-Key": uid()}
            if token:
                headers["Authorization"] = "Bearer " + token
            response = client.request(method, "/api/v1" + path, headers=headers, **kwargs)
            if response.is_error:
                error = response.json().get("error", {})
                raise RuntimeError(f"{method} {path}: HTTP {response.status_code}, {error.get('code')}")
            return response.json()["data"]

        actors = {}
        for role in ("student", "mentor"):
            username = f"qa_async_{role}_{suffix}"
            account = request("POST", "/auth/register", json={"username": username, "password": password, "display_name": "异步复测" + role, "role": role})
            token = request("POST", "/auth/login", json={"username": username, "password": password, "installation_id": uid(), "device_label": "async QA"})["access_token"]
            actors[role] = (account["user_id"], token)
        student, token = actors["student"]
        mentor, mentor_token = actors["mentor"]
        lab = request("GET", "/me", mentor_token)["memberships"][0]["lab_id"]
        application = request("POST", "/mentor-applications", token, json={"mentor_id": mentor, "lab_id": lab})["application"]
        request("POST", f"/mentor-applications/{application['id']}/decision", mentor_token, json={"decision": "approve"})
        for extension, content, mime in (("pdf", pdf_bytes(), "application/pdf"), ("docx", docx_bytes(), "application/vnd.openxmlformats-officedocument.wordprocessingml.document")):
            uploaded = request("POST", "/files", token, data={"purpose": "paper", "lab_id": lab, "client_upload_id": uid()}, files={"file": (f"async-qa.{extension}", content, mime)})
            paper = request("POST", "/papers", token, json={"file_id": uploaded["file_id"], "title": "异步复测 " + extension, "visibility": "private"})
            paper_id = paper["paper_id"]
            for _ in range(20):
                details = request("GET", f"/papers/{paper_id}", token)
                if details["ingest_status"] in ("ready", "failed"):
                    break
                time.sleep(1)
            row = {"format": extension, "file_id": uploaded["file_id"], "paper_id": paper_id, "status": details["ingest_status"], "source_id": details.get("source_id")}
            evidence["papers"].append(row)
            assert row["status"] == "ready" and row["source_id"], row
            source = request("GET", f"/sources/{row['source_id']}", token)
            row["source_text_verified"] = "Synthetic QA paper" in source["excerpt"]
            assert row["source_text_verified"]
        run = request("POST", "/agent-runs", token, json={"kind": "paper_guide", "subject": {"student_id": student, "paper_id": paper_id}, "input": {}})
        run_id = run["run_id"]
        for _ in range(90):
            details = request("GET", f"/agent-runs/{run_id}", token)
            if details["status"] in ("succeeded", "failed", "cancelled"):
                break
            time.sleep(1)
        events = request("GET", f"/agent-runs/{run_id}/events", token)["events"]
        result = details.get("result") or {}
        evidence["run"] = {"id": run_id, "status": details["status"], "step": details["step"], "error": details.get("error"), "outcome": result.get("outcome"), "summary_present": bool(result.get("summary")), "claim_count": len(result.get("claims", [])), "proposal_ids": details.get("proposal_ids"), "event_steps": [event["step"] for event in events]}
        if details["status"] == "succeeded":
            for proposal_id in details.get("proposal_ids", []):
                proposal = request("GET", f"/proposals/{proposal_id}", token)
                if proposal["can_approve"]:
                    applied = request("POST", f"/proposals/{proposal_id}/approve", token, json={"expected_version": proposal["proposal"]["version"]})
                    evidence.setdefault("applied_proposals", []).append({"id": proposal_id, "status": applied["proposal"]["status"], "receipt": applied["execution_receipt"]})
        health = client.get("/health/ready")
        evidence["readiness_http_status"] = health.status_code
        target = Path(__file__).resolve().parents[1] / "docs" / "异步链路修复验证-2026-10-05.json"
        target.write_text(json.dumps(evidence, ensure_ascii=False, indent=2), encoding="utf-8")
        print(json.dumps(evidence, ensure_ascii=False, indent=2))
        assert details["status"] == "succeeded", "Live Agent execution did not succeed; see evidence"


if __name__ == "__main__":
    main()
