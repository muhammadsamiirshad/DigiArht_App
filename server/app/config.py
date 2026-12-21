"""All server settings come from environment variables (or a .env file). Nothing secret is in the code (SEC-10)."""
from functools import lru_cache
from pathlib import Path

from pydantic_settings import BaseSettings, SettingsConfigDict

SERVER_DIR = Path(__file__).resolve().parent.parent


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", env_file_encoding="utf-8", extra="ignore")

    # Supabase
    supabase_url: str = "http://localhost:54321"
    supabase_service_key: str = ""          # service_role / sb_secret_... key: storage uploads and signed links
    supabase_jwt_secret: str = ""           # only for projects still on the legacy HS256 JWT secret
    # How the server reaches the database: "rest" = HTTPS (/rest/v1/rpc, works on Hugging Face Spaces),
    # "sql" = direct PostgreSQL. "auto": sql if DATABASE_URL is set, otherwise rest.
    db_mode: str = "auto"
    database_url: str = ""                  # optional: Supabase "Session pooler" connection string

    # Models
    models_dir: Path = SERVER_DIR / "models"
    grading_manifest: str = "manifest.json"
    outlook_model: str = "outlook_model.json"
    onnx_threads: int = 2
    # Optional: download the models at start-up from a (private) Hugging Face model repo, so the weights are
    # not in a public Space. HF_TOKEN is a read token, kept in the Space's secrets.
    models_repo: str = ""                    # e.g. muhammadzainiqbal/digiarht-models
    models_revision: str = "main"
    hf_token: str = ""

    # Photos
    max_photos: int = 6
    max_photo_bytes: int = 8 * 1024 * 1024
    stored_photo_max_side: int = 1600

    # Push notifications (Firebase Cloud Messaging)
    fcm_enabled: bool = False
    firebase_credentials_file: str = ""     # path to the service-account JSON inside the container

    # Road distance for transport cost (FR-20): "google" or "straight_line"
    routing_provider: str = "straight_line"
    google_maps_server_key: str = ""

    # Background jobs
    run_dispatcher: bool = True              # push notifications from the outbox
    run_expiry_job: bool = True              # backup for pg_cron (expire_deals every 5 min)

    # Abuse limits (SEC-02)
    rate_limit_per_minute: int = 60
    grade_limit_per_minute: int = 6

    # CORS for the admin console
    admin_origins: str = ""                  # only needed if the console is served from another address

    # App behaviour sent to the phone at start-up (change without an app release)
    capture_preset: str = "veryHigh"
    level_tolerance_deg: float = 8.0         # wireframe (a): photo only when the phone is held level
    admin_web_dir: Path = SERVER_DIR / "admin_web"   # Flutter web build of the admin console (Fig. 4.16)
    run_retention_job: bool = True           # PR-03: delete old photos and identity documents
    upload_max_side: int = 1600
    min_app_version: str = "1.0.0"


@lru_cache
def get_settings() -> Settings:
    return Settings()
