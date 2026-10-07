"""Transport identifiers to the independent Agent; never send business data."""
import json
import urllib.error
import urllib.request
from urllib.parse import urlsplit

from app.config import settings


class DispatchError(Exception):
    def __init__(self, code, message, *, retryable=False, http_status=None):
        super().__init__(message)
        self.code, self.retryable = code, retryable
        self.http_status = http_status


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None  # Do not forward the receiver credential to another URL.


def validate_dispatch_config():
    parsed = urlsplit(settings.agent_dispatch_url)
    if (parsed.scheme not in {"http", "https"} or not parsed.hostname
            or parsed.username or parsed.password or parsed.query or parsed.fragment
            or parsed.path.rstrip("/") != "/internal/v1/tasks"):
        raise DispatchError("AGENT_DISPATCH_NOT_CONFIGURED", "请配置完整的 Agent /internal/v1/tasks 地址")
    key = settings.agent_receiver_key.get_secret_value() if settings.agent_receiver_key else ""
    if len(key) < 32:
        raise DispatchError("AGENT_RECEIVER_KEY_NOT_CONFIGURED", "Agent 接收密钥需至少32字符")
    internal_key = settings.internal_service_key.get_secret_value() if settings.internal_service_key else ""
    if len(internal_key) < 32:
        raise DispatchError("SERVICE_NOT_CONFIGURED", "后端内部服务密钥需至少32字符")


def send_task(run_id, event_id):
    validate_dispatch_config()
    request = urllib.request.Request(settings.agent_dispatch_url,
        data=json.dumps({"schema_version": 1, "run_id": run_id, "event_id": event_id}).encode(),
        headers={"Content-Type": "application/json",
                 "X-Agent-Key": settings.agent_receiver_key.get_secret_value()})
    try:
        # Ignore system proxies for a private-network service connection.
        opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())
        with opener.open(request, timeout=settings.agent_dispatch_timeout_seconds) as response:
            if response.status != 202:
                raise DispatchError("AGENT_DISPATCH_RESPONSE_INVALID", "Agent 接收接口未返回202", retryable=True)
    except urllib.error.HTTPError as exc:
        if exc.code in {401, 403}:
            raise DispatchError("AGENT_RECEIVER_UNAUTHORIZED", "Agent 接收密钥无效或访问被拒绝", http_status=exc.code) from None
        transient = exc.code in {408, 409, 425, 429} or exc.code >= 500
        raise DispatchError("AGENT_DISPATCH_HTTP_ERROR", f"Agent 接收接口返回HTTP {exc.code}",
                            retryable=transient, http_status=exc.code) from None
    except (urllib.error.URLError, TimeoutError, OSError):
        raise DispatchError("AGENT_DISPATCH_UNAVAILABLE", "Agent 暂时不可达，将重试投递", retryable=True) from None
