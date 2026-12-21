"""Models loaded once at start-up and shared by all requests."""
from __future__ import annotations

import logging

from .config import get_settings
from .errors import ApiError

log = logging.getLogger("digiarht")
engine = None
outlook = None
load_error: str | None = None


def download_models():
    """Fetch manifest.json + the ONNX files from MODELS_REPO into MODELS_DIR (skipped when not configured)."""
    s = get_settings()
    if not s.models_repo:
        return
    from huggingface_hub import snapshot_download
    s.models_dir.mkdir(parents=True, exist_ok=True)
    snapshot_download(repo_id=s.models_repo, revision=s.models_revision, local_dir=str(s.models_dir),
                      token=s.hf_token or None, allow_patterns=["*.onnx", "*.json"])
    log.info("models downloaded from %s@%s", s.models_repo, s.models_revision)


def load():
    global engine, outlook, load_error
    s = get_settings()
    try:
        download_models()
    except Exception as e:
        log.error("model download failed: %s", e)
    from .price.service import Outlook
    try:
        outlook = Outlook(s.models_dir / s.outlook_model)
    except Exception as e:                                   # price outlook is optional
        log.warning("outlook model not loaded: %s", e)
    try:
        from .grading.engine import GradingEngine
        engine = GradingEngine(s.models_dir, s.grading_manifest, s.onnx_threads)
        load_error = None
        log.info("grading models loaded: %s", engine.version)
    except Exception as e:
        engine = None
        load_error = f"{type(e).__name__}: {e}"
        log.error("grading models NOT loaded: %s", load_error)


def get_engine():
    if engine is None:
        raise ApiError("MODELS_NOT_LOADED")
    return engine
