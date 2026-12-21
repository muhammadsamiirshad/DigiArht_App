"""Supabase Storage through its REST API, with the service key (server only)."""
from __future__ import annotations

import httpx

from .config import get_settings
from .errors import ApiError


def _headers(extra: dict | None = None) -> dict:
    key = get_settings().supabase_service_key
    h = {"apikey": key}
    if key.startswith("eyJ"):                  # legacy service_role JWT
        h["Authorization"] = f"Bearer {key}"
    return {**h, **(extra or {})}


def _base() -> str:
    return get_settings().supabase_url.rstrip("/") + "/storage/v1"


def upload(bucket: str, path: str, data: bytes, content_type: str = "image/jpeg"):
    r = httpx.post(f"{_base()}/object/{bucket}/{path}", content=data, timeout=30,
                   headers=_headers({"Content-Type": content_type, "x-upsert": "true"}))
    if r.status_code >= 300:
        raise ApiError("STORAGE_FAILED", {"status": r.status_code})


def signed_urls(bucket: str, paths: list[str], expires_in: int = 600) -> list[str]:
    if not paths:
        return []
    r = httpx.post(f"{_base()}/object/sign/{bucket}", json={"expiresIn": expires_in, "paths": paths},
                   headers=_headers(), timeout=15)
    if r.status_code >= 300:
        raise ApiError("STORAGE_FAILED", {"status": r.status_code})
    out = []
    for item in r.json():
        u = item.get("signedURL") or item.get("signedUrl")
        out.append(None if not u else (u if u.startswith("http") else _base() + u))
    return out


def delete(bucket: str, paths: list[str]):
    """PR-03 retention: remove files. Missing files are not an error."""
    if not paths:
        return
    r = httpx.request("DELETE", f"{_base()}/object/{bucket}", json={"prefixes": paths}, headers=_headers(), timeout=30)
    if r.status_code >= 300:
        raise ApiError("STORAGE_FAILED", {"status": r.status_code})
