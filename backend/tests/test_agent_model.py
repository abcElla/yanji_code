import io
import json
import urllib.error

import pytest
from pydantic import SecretStr

from app import worker
from app.config import settings


@pytest.fixture
def qwen_settings(monkeypatch):
    monkeypatch.setattr(settings, "agent_model_name", "qwen-plus")
    monkeypatch.setattr(settings, "agent_model_url", "https://example.test/chat/completions")
    monkeypatch.setattr(settings, "agent_model_key", SecretStr("synthetic-test-key"))


def test_qwen_json_request_and_server_attempt(qwen_settings, monkeypatch):
    def respond(request, timeout):
        body = json.loads(request.data)
        assert body["response_format"] == {"type": "json_object"}
        assert body["enable_thinking"] is False and body["stream"] is False
        assert "JSON Schema" in body["messages"][0]["content"]
        assert timeout == 60
        content = {"attempt": 999, "result": {"outcome": "insufficient_evidence", "summary": "缺少资料",
                   "claims": [], "missing_inputs": [], "limitations": []}, "proposal_drafts": []}
        return io.BytesIO(json.dumps({"choices": [{"finish_reason": "stop", "message": {"content": json.dumps(content)}}]}).encode())
    monkeypatch.setattr(worker.urllib.request, "urlopen", respond)
    assert worker.model_result({"attempt": 2}).attempt == 2


@pytest.mark.parametrize("status,code,retryable", [(401, "MODEL_AUTH_FAILED", False),
    (403, "MODEL_ACCESS_DENIED", False), (429, "MODEL_RATE_LIMITED", True), (503, "MODEL_REQUEST_FAILED", True)])
def test_provider_errors_are_safe(qwen_settings, monkeypatch, status, code, retryable):
    def fail(*_args, **_kwargs):
        raise urllib.error.HTTPError("https://example.test", status, "provider body must stay private", {}, None)
    monkeypatch.setattr(worker.urllib.request, "urlopen", fail)
    with pytest.raises(worker.WorkerFailure) as error:
        worker.model_result({"attempt": 1})
    assert error.value.code == code and error.value.retryable is retryable
    assert "provider body" not in str(error.value)
