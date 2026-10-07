"""Shared Result<T> wire format for all JSON responses."""
from typing import Any, Generic, TypeVar
from pydantic import BaseModel
from app.time_utils import response_times

T = TypeVar("T")
UNSET = object()


class Result(BaseModel, Generic[T]):
    code: int = 0
    data: T
    message: str = "success"


def success(data: Any, next_cursor=UNSET):
    if next_cursor is not UNSET:
        data = {**data, "next_cursor": next_cursor}
    return {"code": 0, "data": response_times(data), "message": "success"}


def failure(status: int, error_code: str, message: str, details=None, retryable=False):
    return {"code": status * 100,
            "data": {"error_code": error_code, "retryable": retryable, "details": details or {}},
            "message": message}
