"""
End-to-end API test: local PostgreSQL + PostGIS (Supabase stand-in + migrations), stand-in ONNX
models, storage mocked. Skipped automatically if no local database is reachable.

    TEST_DB_ADMIN_URL=postgresql://postgres@127.0.0.1/postgres pytest -q tests/test_api.py
"""
import io
import os
import subprocess
import time
import uuid
from pathlib import Path

import numpy as np
import psycopg
import pytest
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
ADMIN_URL = os.environ.get("TEST_DB_ADMIN_URL", "postgresql://postgres@127.0.0.1/postgres")
DB = "dg_api_test2"
SECRET = "test-secret-at-least-32-characters-long!!"


def _db_available():
    try:
        psycopg.connect(ADMIN_URL, connect_timeout=2).close()
        return True
    except Exception:
        return False


pytestmark = pytest.mark.skipif(not _db_available(), reason="no local PostgreSQL")


@pytest.fixture(scope="module")
def client(tmp_path_factory):
    yield from make_client(tmp_path_factory)


def make_client(tmp_path_factory):
    with psycopg.connect(ADMIN_URL, autocommit=True) as c:
        c.execute(f"drop database if exists {DB}")
        c.execute(f"create database {DB}")
        for r in ("anon", "authenticated", "service_role"):
            try:
                c.execute(f"drop role if exists {r}")
            except psycopg.Error:
                pass
    sql = "".join((ROOT / "supabase" / p).read_text() for p in
                  ["tests/00_local_stub.sql", "migrations/0001_schema.sql", "migrations/0002_functions.sql",
                   "migrations/0003_security.sql", "migrations/0004_storage_realtime.sql",
                   "migrations/0006_server_rpc.sql"])
    url = ADMIN_URL.rsplit("/", 1)[0] + "/" + DB
    subprocess.run(["psql", url, "-q", "-v", "ON_ERROR_STOP=1"], input=sql, text=True, check=True,
                   capture_output=True)
    models = tmp_path_factory.mktemp("models")
    subprocess.run(["python", str(ROOT / "server/tools/make_dummy_models.py"), str(models)], check=True,
                   capture_output=True)
    (models / "outlook_model.json").write_bytes((ROOT / "server/models/outlook_model.json").read_bytes())
    os.environ.update(DATABASE_URL=url, SUPABASE_JWT_SECRET=SECRET, MODELS_DIR=str(models),
                      RUN_DISPATCHER="false", RUN_EXPIRY_JOB="false", FCM_ENABLED="false")
    from app.config import get_settings
    get_settings.cache_clear()
    from app import storage
    uploaded = {}
    storage.upload = lambda bucket, path, data, content_type="image/jpeg": uploaded.__setitem__((bucket, path), data)
    storage.signed_urls = lambda bucket, paths, expires_in=600: [f"https://signed/{bucket}/{p}" for p in paths]
    deleted = []
    storage.delete = lambda bucket, paths: deleted.append((bucket, len(paths)))
    from fastapi.testclient import TestClient
    from app.main import create_app
    with TestClient(create_app()) as tc:
        tc.db_url = url
        tc.uploaded = uploaded
        tc.deleted = deleted
        yield tc


def token(uid, role="authenticated"):
    import jwt
    return jwt.encode({"sub": str(uid), "aud": "authenticated", "role": role, "exp": int(time.time()) + 3600},
                      SECRET, algorithm="HS256")


def H(uid):
    return {"Authorization": f"Bearer {token(uid)}"}


def photo(color=(220, 180, 40), size=(1600, 1200), seed=0):
    rng = np.random.default_rng(seed)
    a = np.clip(np.array(color)[None, None, :] + rng.normal(0, 35, (size[1], size[0], 3)), 0, 255).astype(np.uint8)
    buf = io.BytesIO()
    Image.fromarray(a).save(buf, format="JPEG", quality=90)
    return buf.getvalue()


@pytest.fixture(scope="module")
def world(client):
    ids = {k: uuid.uuid4() for k in ("F", "A", "X")}
    with psycopg.connect(client.db_url, autocommit=True) as c:
        for i, (k, v) in enumerate(ids.items()):
            c.execute("insert into auth.users (id, phone) values (%s, %s)", (v, f"92301000000{i}"))
        c.execute("insert into public.profiles (id, role, full_name, district, device_id) values (%s,'farmer','Farmer','Okara','d1')", (ids["F"],))
        c.execute("insert into public.profiles (id, role, full_name, device_id) values (%s,'agent','Agent','d2')", (ids["A"],))
        c.execute("insert into public.profiles (id, role, full_name) values (%s,'admin','Admin')", (ids["X"],))
        lid = c.execute("""insert into public.listings (farmer_id, quantity_kg, min_price, transport_terms, location)
                           values (%s, 1000, 2000, 'buyer_collects', 'SRID=4326;POINT(73.4534 30.8138)') returning id""",
                        (ids["F"],)).fetchone()[0]
        sid = c.execute("""insert into public.verification_submissions (agent_id, document_paths, business_name)
                           values (%s, %s, 'Shop') returning id""",
                        (ids["A"], [f"{ids['A']}/cnic_front-1.jpg", f"{ids['A']}/cnic_back-1.jpg"])).fetchone()[0]
    ids["L"], ids["S"] = lid, sid
    return ids


def test_health_and_auth(client, world):
    h = client.get("/health").json()
    assert h["grading_model"] == "dummy-0.1" and h["outlook_model"] == "outlook-v1"
    assert client.get("/config").status_code == 401                                        # Appendix B: 401
    assert client.get("/config", headers={"Authorization": "Bearer nonsense"}).json()["detail"]["code"] == "UNAUTHENTICATED"
    assert client.get("/config", headers=H(world["F"])).json()["photos_required"] == 3


def test_fr09_photo_checks_and_count(client, world):
    files = [("photos", (f"{i}.jpg", photo(), "image/jpeg")) for i in range(2)]
    files.append(("photos", ("dark.jpg", photo(color=(5, 5, 5)), "image/jpeg")))
    r = client.post(f"/listings/{world['L']}/grade", files=files, headers=H(world["F"]))
    d = r.json()["detail"]
    assert r.status_code == 422 and d["code"] == "PHOTO_REJECTED" and d["photos"][0]["index"] == 2
    assert "too_dark" in d["photos"][0]["reasons"]
    assert client.post(f"/listings/{world['L']}/grade", files=files[:1], headers=H(world["F"])).json()["detail"]["code"] == "TOO_FEW_PHOTOS"
    assert client.post(f"/listings/{world['L']}/grade", files=files[:3], headers=H(world["A"])).status_code == 403   # Appendix B: 403


def test_admin_verification_and_rate(client, world):
    assert client.post("/admin/market-rates", json={"rate_low": 1, "rate_high": 2, "rate_date": "2026-01-01"},
                       headers=H(world["F"])).status_code == 403
    docs = client.get(f"/admin/verifications/{world['S']}/documents", headers=H(world["X"])).json()["documents"]
    assert [d["name"] for d in docs] == ["cnic_front", "cnic_back"] and docs[0]["url"].startswith("https://signed/agent-docs/")
    assert client.post(f"/admin/verifications/{world['S']}", json={"decision": "reject"},
                       headers=H(world["X"])).json()["detail"]["code"] == "BAD_INPUT"          # a rejection needs a note
    assert client.post(f"/admin/verifications/{world['S']}", json={"decision": "approve", "note": "ok"},
                       headers=H(world["X"])).json() == {"status": "approved"}
    r = client.put("/admin/settings/fulfilment_window_hours", json={"value": 24}, headers=H(world["X"]))
    assert r.json() == {"key": "fulfilment_window_hours", "value": 24}
    assert client.put("/admin/settings/max_bid", json={"value": 5}, headers=H(world["X"])).status_code == 422


def test_uc02_to_uc08_full_flow(client, world):
    L, F, A = world["L"], world["F"], world["A"]
    files = [("photos", (f"{i}.jpg", photo(seed=i), "image/jpeg")) for i in range(3)]
    meta = '{"captured_at": ["2026-12-15T10:00:00Z","2026-12-15T10:00:10Z","2026-12-15T10:00:20Z"], "device_model": "SM-A145F"}'
    r = client.post(f"/listings/{L}/grade", files=files, data={"meta": meta}, headers=H(F))
    assert r.status_code == 200, r.text
    g = r.json()
    assert g["model_version"] == "dummy-0.1" and g["grade"] in ("good", "medium", "moldy") and 0 <= g["quality_score"] <= 10
    assert len(g["sample_results"]) == 3 and abs(sum(g["probabilities"].values()) - 1) < 1e-6
    assert client.post(f"/listings/{L}/grade", files=files, headers=H(F)).json()["detail"]["code"] == "ALREADY_GRADED"
    im = Image.open(io.BytesIO(next(v for k, v in client.uploaded.items() if k[0] == "grain-photos")))
    assert max(im.size) <= 1600 and not im.getexif()                                    # no EXIF / GPS in stored photos
    with psycopg.connect(client.db_url) as c:
        assert c.execute("select count(*) from public.sample_images where listing_id=%s and device_model='SM-A145F'",
                         (L,)).fetchone()[0] == 3

    # FR-33: no current rate yet -> stored AMIS price, marked older data
    with psycopg.connect(client.db_url, autocommit=True) as c:
        c.execute("""insert into public.market_prices (market_id, price_date, price_per_40kg)
                     select id, '2026-07-01', 2406.8 from public.markets where name='Okara'""")
    p = client.post(f"/listings/{L}/price", headers=H(F)).json()
    assert p["available"] and p["is_stale"] and p["data_source"] == "amis_stored"
    r = client.post("/admin/market-rates", json={"rate_low": 2300, "rate_high": 2600,
                                                 "rate_date": time.strftime("%Y-%m-%d")}, headers=H(world["X"]))
    assert r.status_code == 200, r.text
    p = client.post(f"/listings/{L}/price", headers=H(F)).json()
    assert p["data_source"] == "market_rate" and not p["is_stale"] and p["market"] == "Okara"
    assert p["model_version"] == "price-rules-v1+outlook-v1" and p["outlook"]["horizon_months"] == 3

    assert client.post(f"/listings/{L}/bids", json={"amount_per_40kg": 2500}, headers=H(A)).json()["detail"]["code"] == "LISTING_NOT_ACTIVE"
    assert client.post(f"/listings/{L}/publish", headers=H(F)).json() == {"status": "active"}
    r = client.post(f"/listings/{L}/bids", json={"amount_per_40kg": 2500}, headers=H(A))
    assert r.status_code == 201 and r.json()["highest_bid"] == 2500                     # Fig. 4.10: 201 Created
    r = client.post(f"/listings/{L}/bids", json={"amount_per_40kg": 2505}, headers=H(A))
    assert r.status_code == 409 and r.json()["detail"]["code"] == "BID_NOT_HIGHER"       # Appendix B: 409
    assert client.post(f"/listings/{L}/bids", json={"amount_per_40kg": 2600}, headers=H(F)).status_code == 403

    t = client.post("/transport-estimate", json={"listing_id": str(L), "origin_lat": 31.0, "origin_lng": 73.5,
                                                  "rate_per_km": 50}, headers=H(A)).json()
    assert t["approximate"] and 20 < t["distance_km"] < 35 and t["cost"] > 0
    assert client.get(f"/listings/{L}/photos", headers=H(A)).json()["urls"][0].startswith("https://signed/grain-photos/")

    with psycopg.connect(client.db_url) as c:
        bid = c.execute("select id from public.bids where listing_id=%s", (L,)).fetchone()[0]
    d = client.post(f"/listings/{L}/accept", json={"bid_id": str(bid)}, headers=H(F)).json()
    assert "deal_id" in d and "window_ends_at" in d
    assert client.post(f"/deals/{d['deal_id']}/report", json={"reason": "x"}, headers=H(F)).status_code == 422
    assert client.post(f"/deals/{d['deal_id']}/confirm", headers=H(A)).json() == {"status": "in_fulfilment"}
    assert client.post(f"/deals/{d['deal_id']}/confirm", headers=H(F)).json() == {"status": "completed"}
    assert client.post("/listings/not-a-uuid/publish", headers=H(F)).json()["detail"]["code"] == "BAD_INPUT"


def test_quick_grain_check_saves_nothing(client, world):
    with psycopg.connect(client.db_url) as c:
        before = c.execute("select (select count(*) from public.listings) + (select count(*) from public.grade_results)"
                           " + (select count(*) from public.price_estimates)").fetchone()[0]
    n_uploads = len(client.uploaded)
    files = [("photos", (f"{i}.jpg", photo(seed=10 + i), "image/jpeg")) for i in range(2)]
    r = client.post("/grade-check", files=files, data={"lat": "30.80", "lng": "73.45"}, headers=H(world["A"]))
    assert r.status_code == 200, r.text
    d = r.json()
    assert d["saved"] is False and d["grade"] in ("good", "medium", "moldy") and len(d["sample_results"]) == 2
    assert d["price"]["available"] and d["price"]["market"] == "Okara"
    r = client.post("/grade-check", files=[("photos", ("d.jpg", photo(color=(5, 5, 5)), "image/jpeg"))], headers=H(world["F"]))
    assert r.status_code == 422 and r.json()["detail"]["code"] == "PHOTO_REJECTED"
    assert client.post("/grade-check", files=files).status_code == 401
    assert client.post("/grade-check", files=files, data={"lat": "30.8"}, headers=H(world["F"])).status_code == 422
    with psycopg.connect(client.db_url) as c:
        after = c.execute("select (select count(*) from public.listings) + (select count(*) from public.grade_results)"
                          " + (select count(*) from public.price_estimates)").fetchone()[0]
    assert after == before and len(client.uploaded) == n_uploads


def test_dispatcher_and_retention(client, world):
    from app import push
    assert push.dispatch_once() > 0
    with psycopg.connect(client.db_url, autocommit=True) as c:
        assert c.execute("select count(*) from public.notifications where pushed_at is null").fetchone()[0] == 0
        c.execute("alter table public.listings disable trigger listings_before_write")
        c.execute("update public.listings set updated_at = now() - interval '400 days'")
        c.execute("alter table public.listings enable trigger listings_before_write")
    assert push.retention_once() == 3 and client.deleted == [("grain-photos", 3)]
    with psycopg.connect(client.db_url) as c:
        assert c.execute("select count(*) from public.sample_images where deleted_at is null").fetchone()[0] == 0


def test_uc14_suspend_with_duration(client, world):
    r = client.post(f"/admin/users/{world['A']}/suspend", json={"reason": "fake bids", "duration_days": 7},
                    headers=H(world["X"]))
    assert r.status_code == 200 and r.json()["status"] == "suspended"
    assert client.get("/config", headers=H(world["A"])).json()["detail"]["code"] == "ACCOUNT_SUSPENDED"
    assert client.post(f"/admin/users/{world['A']}/unsuspend", json={}, headers=H(world["X"])).json() == {"status": "active"}
    assert client.get("/config", headers=H(world["A"])).status_code == 200
