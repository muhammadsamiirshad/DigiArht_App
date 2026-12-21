"""
DigiArht application server: grading service, price service and marketplace service (DD-03).

    uvicorn app.main:app --host 0.0.0.0 --port 8000
"""
import logging
from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles

from . import db, push, state
from .config import get_settings
from .routers import admin, check, listings, market, meta

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")


@asynccontextmanager
async def lifespan(app: FastAPI):
    state.load()
    db.init_pool()
    push.start()
    yield
    push.stop()
    db.close_pool()


def create_app(with_lifespan: bool = True) -> FastAPI:
    app = FastAPI(title="DigiArht API", version="1.0.0", lifespan=lifespan if with_lifespan else None)
    s = get_settings()
    origins = [o.strip() for o in s.admin_origins.split(",") if o.strip()]
    if origins:
        app.add_middleware(CORSMiddleware, allow_origins=origins, allow_methods=["GET", "POST", "PUT"],
                           allow_headers=["Authorization", "Content-Type"])
    for r in (meta.router, listings.router, market.router, admin.router, check.router):
        app.include_router(r)
    # The administrator console is the Flutter web build, served by this server (Fig. 4.2, 4.16)
    if (s.admin_web_dir / "index.html").exists():
        app.mount("/console", StaticFiles(directory=s.admin_web_dir, html=True), name="console")
    return app


app = create_app()
