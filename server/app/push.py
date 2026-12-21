"""
Background jobs:
  * dispatcher: sends rows of public.notifications to the users' phones with Firebase Cloud
    Messaging (FR-28, INT-06), then marks them pushed. The in-app inbox reads the same rows,
    so nothing is lost if a push fails.
  * expiry: calls expire_deals() every 5 minutes, as a backup for the pg_cron job (DD-07).
  * retention: once a day, deletes grain photos and identity documents past the retention period (PR-03).
"""
from __future__ import annotations

import logging
import threading
import time

from . import db
from .config import get_settings
from . import storage
from .messages import push_text

log = logging.getLogger("digiarht.jobs")
_stop = threading.Event()
_fcm_app = None


def _fcm():
    global _fcm_app
    if _fcm_app is None:
        import firebase_admin
        from firebase_admin import credentials
        _fcm_app = firebase_admin.initialize_app(credentials.Certificate(get_settings().firebase_credentials_file))
    return _fcm_app


def _send(tokens: list[str], title: str, body: str, data: dict) -> list[str]:
    """Returns the tokens that are no longer valid."""
    from firebase_admin import messaging
    msgs = [messaging.Message(token=t, notification=messaging.Notification(title=title, body=body),
                              data={k: str(v) for k, v in data.items()},
                              android=messaging.AndroidConfig(priority="high"))
            for t in tokens]
    resp = messaging.send_each(msgs, app=_fcm())
    dead = []
    for t, r in zip(tokens, resp.responses):
        if not r.success and r.exception is not None and type(r.exception).__name__ in ("UnregisteredError", "SenderIdMismatchError"):
            dead.append(t)
    return dead


def dispatch_once(limit: int = 100) -> int:
    """Takes unsent notifications (marked sent in the same step) and pushes them; a failed push is put back."""
    s = get_settings()
    rows = db.call("srv_take_notifications", p_limit=limit) or []
    for r in rows:
        if not (s.fcm_enabled and r.get("fcm_token")):
            continue                                       # in-app inbox only
        try:
            title, body = push_text(r["kind"], r["data"], r["language"])
            if _send([r["fcm_token"]], title, body, {"kind": r["kind"], **r["data"]}):
                db.call("srv_clear_push_token", p_user=r["user_id"])
        except Exception:
            log.exception("push failed for notification %s", r["id"])
            db.call("srv_push_failed", p_id=r["id"])
    return len(rows)


def retention_once() -> int:
    """PR-03 / DIR-05: delete files past the retention period, then mark them deleted."""
    files = db.call("srv_expired_files") or {}
    imgs, docs = files.get("images") or [], files.get("documents") or []
    if imgs:
        storage.delete("grain-photos", [i["path"] for i in imgs])
    for d in docs:
        storage.delete("agent-docs", d["paths"])
    if imgs or docs:
        db.call("srv_mark_files_deleted", p_images=db.jsonb([i["id"] for i in imgs]),
                p_documents=db.jsonb([d["id"] for d in docs]))
    return len(imgs) + sum(len(d["paths"]) for d in docs)


def _loop():
    s = get_settings()
    last_expiry = last_retention = 0.0
    while not _stop.is_set():
        try:
            if s.run_dispatcher and s.fcm_enabled:             # without Firebase the inbox is enough
                while dispatch_once() == 100:
                    pass
            if s.run_expiry_job and time.monotonic() - last_expiry > 300:
                n = db.call("expire_deals")
                last_expiry = time.monotonic()
                if n:
                    log.info("expired %s deals", n)
            if s.run_retention_job and time.monotonic() - last_retention > 86400:
                last_retention = time.monotonic()
                n = retention_once()
                if n:
                    log.info("retention: deleted %s files", n)
        except Exception:
            log.exception("background job error")
        _stop.wait(3.0)


def start():
    _stop.clear()
    threading.Thread(target=_loop, name="digiarht-jobs", daemon=True).start()


def stop():
    _stop.set()
