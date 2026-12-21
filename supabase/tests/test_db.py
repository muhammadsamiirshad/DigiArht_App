"""
Database tests against a LOCAL PostgreSQL + PostGIS loaded with tests/00_local_stub.sql and
migrations 0001-0004 and 0006 (tests/run_db_tests.sh does this). Each test names the requirement it checks.
"""
import json
import os
import threading
import uuid
from decimal import Decimal

import psycopg
import pytest

DB_URL = os.environ.get("DB_URL", "postgresql://postgres@127.0.0.1/dg2") + "?options=-csearch_path%3Dpublic,extensions"
OKARA = (30.8138, 73.4534)
NEAR = (30.90, 73.50)              # about 10 km away


def conn():
    return psycopg.connect(DB_URL, autocommit=True)


def q(c, sql, *args):
    with c.cursor() as cur:
        cur.execute(sql, args)
        try:
            return cur.fetchall()
        except psycopg.ProgrammingError:
            return None


def as_user(c, uid, sql, *args):
    """One statement as the app: role authenticated, auth.uid() = uid."""
    with c.transaction():
        q(c, "set local role authenticated")
        q(c, "select set_config('request.jwt.claim.sub', %s, true)", str(uid))
        return q(c, sql, *args)


def fails(code, fn, *a):
    with pytest.raises(psycopg.Error) as e:
        fn(*a)
    assert code in str(e.value), str(e.value)


def point(lat, lng):
    return f"SRID=4326;POINT({lng} {lat})"


OKARA_MARKET = {}


@pytest.fixture(scope="module")
def db():
    c = conn()
    for t in ("admin_actions", "notifications", "penalties", "deals", "bids", "market_listings", "price_estimates",
              "grade_results", "sample_images", "listings", "market_rates", "verification_submissions", "profiles"):
        q(c, f"truncate public.{t} cascade")
    q(c, "truncate auth.users cascade")
    OKARA_MARKET["id"] = q(c, "select id from public.markets where name='Okara'")[0][0]
    ids = {k: uuid.uuid4() for k in ("F", "F2", "A1", "A2", "X")}
    for i, (k, v) in enumerate(ids.items()):
        q(c, "insert into auth.users (id, phone) values (%s, %s)", v, f"92300000000{i}")
    return c, ids


def make_profile(c, uid, role, name, device):
    as_user(c, uid, "insert into public.profiles (id, role, full_name, district, device_id) values (%s,%s,%s,'Okara',%s)",
            uid, role, name, device)


def test_fr01_02_04_profiles(db):
    c, ids = db
    make_profile(c, ids["F"], "farmer", "Farmer One", "dev-f")
    make_profile(c, ids["F2"], "farmer", "Farmer Two", "dev-f2")
    make_profile(c, ids["A1"], "agent", "Agent One", "dev-a1")
    make_profile(c, ids["A2"], "agent", "Agent Two", "dev-a2")
    q(c, "insert into public.profiles (id, role, full_name) values (%s, 'admin', 'Admin')", ids["X"])   # team-created
    assert q(c, "select phone, verified, rating from public.profiles where id=%s", ids["A1"])[0] == ("923000000002", False, 5)
    u = uuid.uuid4()
    q(c, "insert into auth.users (id, phone) values (%s, '923009999999')", u)
    fails("row-level security", make_profile, c, u, "admin", "Hacker", "dev-x")        # no self-made admins (UC-15)
    with pytest.raises(psycopg.Error) as e:                                              # FR-04
        make_profile(c, u, "farmer", "Same Phone", "dev-f")
    assert "duplicate key" in str(e.value) or "DEVICE_ALREADY_USED" in str(e.value)   # 0010 gives the clear code
    fails("permission denied", as_user, c, ids["F"], "update public.profiles set role='agent' where id=%s", ids["F"])
    fails("permission denied", as_user, c, ids["A1"], "update public.profiles set verified=true where id=%s", ids["A1"])
    as_user(c, ids["F"], "update public.profiles set language='en', fcm_token='tok' where id=%s", ids["F"])
    assert as_user(c, ids["F"], "select count(*) from public.profiles")[0][0] == 1


LISTING = {}


def new_listing(c, farmer, at=OKARA, qty=2000, minp=2200, terms="buyer_collects"):
    return as_user(c, farmer, """insert into public.listings (farmer_id, quantity_kg, min_price, transport_terms, location)
                                 values (%s, %s, %s, %s, %s) returning id""", farmer, qty, minp, terms, point(*at))[0][0]


def grade(c, farmer, listing, g="good", score=9.4):
    q(c, """select public.save_grade_result(%s,%s,'grading-v2-fold0',%s,%s::numeric,'{"good":0.9,"medium":0.08,"moldy":0.02}'::jsonb,
            '{}'::jsonb,'[]'::jsonb,'[{"path":"x/y/1.jpg","captured_at":"2026-12-15T10:00:00Z","device_model":"SM-A145"}]'::jsonb)""",
      listing, farmer, g, score)


def price(c, listing, low=2300, high=2600):
    q(c, "select public.save_price_estimate(%s,%s,null,%s,%s,'[]'::jsonb,false,'price-rules-v1+outlook-v1','{}'::jsonb)",
      listing, OKARA_MARKET["id"], low, high)


def test_fr05_06_11_listing_and_grade(db):
    c, ids = db
    L = LISTING["id"] = new_listing(c, ids["F"])
    lat, lng = q(c, "select st_y(approx_location::geometry), st_x(approx_location::geometry) from public.listings where id=%s", L)[0]
    assert (lat, lng) == (30.82, 73.46)                                                # PR-02 rounding
    fails("LISTING_NOT_GRADED", q, c, "select public.publish_listing(%s,%s)", ids["F"], L)
    fails("row-level security", new_listing, c, ids["A1"])                             # agents cannot list
    fails("transport_terms", new_listing, c, ids["F"], OKARA, 10, 10, "negotiable")    # only the two terms
    grade(c, ids["F"], L)
    assert q(c, "select count(*) from public.sample_images where listing_id=%s and device_model='SM-A145'", L)[0][0] == 1
    fails("ALREADY_GRADED", grade, c, ids["F"], L, "medium", 5.0)                      # FR-11
    fails("permission denied", as_user, c, ids["F"], "update public.grade_results set grade='good'")
    fails("permission denied", as_user, c, ids["F"], "insert into public.grade_results (listing_id) values (%s)", L)
    price(c, L)
    ov = as_user(c, ids["F"], "select grade, quality_score, price_low, price_high from public.listing_overview where id=%s", L)
    assert ov == [("good", Decimal("9.4"), 2300, 2600)]
    q(c, "select public.publish_listing(%s,%s)", ids["F"], L)
    fails("LISTING_NOT_DRAFT", grade, c, ids["F"], L)


def test_wireframe_f_edit_transport_terms(db):
    c, ids = db
    L = LISTING["id"]
    as_user(c, ids["F"], "update public.listings set transport_terms='farmer_delivers' where id=%s", L)
    fails("LISTING_LOCKED", as_user, c, ids["F"], "update public.listings set min_price=1 where id=%s", L)
    as_user(c, ids["F"], "update public.listings set transport_terms='buyer_collects' where id=%s", L)


def test_fr18_19_pr02_market_view(db):
    c, ids = db
    L = LISTING["id"]
    row = as_user(c, ids["A1"], "select grade, approx_lat, approx_lng, district, price_low from public.market_listings where listing_id=%s", L)
    assert row == [("good", 30.82, 73.46, "Okara", 2300)]
    assert as_user(c, ids["A1"], "select count(*) from public.listings")[0][0] == 0
    near = as_user(c, ids["A1"], "select round(distance_km::numeric,0) from public.nearby_listings(%s,%s,50)", *NEAR)
    assert len(near) == 1 and 5 <= near[0][0] <= 15
    assert as_user(c, ids["A1"], "select count(*) from public.nearby_listings(%s,%s,50,null,null,array['moldy'])", *NEAR)[0][0] == 0
    assert as_user(c, ids["A1"], "select count(*) from public.nearby_listings(%s,%s,50,5000)", *NEAR)[0][0] == 0
    assert q(c, "select public.nearest_market(%s,%s)", *NEAR)[0][0] == OKARA_MARKET["id"]


def test_fr17_uc09_uc13_verification(db):
    c, ids = db
    L = LISTING["id"]
    fails("AGENT_NOT_VERIFIED", q, c, "select public.place_bid(%s,%s,2300)", ids["A1"], L)
    fails("BAD_DOCUMENT_PATH", as_user, c, ids["A2"], "select public.submit_verification('S','M',%s)",
          [f"{ids['A1']}/cnic_front-1.jpg", f"{ids['A1']}/cnic_back-1.jpg"])           # only own folder
    fails("NOT_AN_AGENT", as_user, c, ids["F"], "select public.submit_verification('S','M',%s)", ["a", "b"])
    for a in ("A1", "A2"):
        paths = [f"{ids[a]}/cnic_front-1.jpg", f"{ids[a]}/cnic_back-1.jpg"]
        as_user(c, ids[a], "select public.submit_verification('Shop','Okara Grain Market',%s)", paths)
    fails("ALREADY_SUBMITTED", as_user, c, ids["A1"], "select public.submit_verification('S','M',%s)",
          [f"{ids['A1']}/cnic_front-2.jpg", f"{ids['A1']}/cnic_back-2.jpg"])
    s1, s2 = (q(c, "select id from public.verification_submissions where agent_id=%s", ids[a])[0][0] for a in ("A1", "A2"))
    fails("NOT_ADMIN", q, c, "select public.review_submission(%s,%s,true,null)", ids["F"], s1)
    assert q(c, "select public.review_submission(%s,%s,false,'blurred CNIC')", ids["X"], s1)[0][0] == "rejected"
    assert q(c, "select verified from public.profiles where id=%s", ids["A1"])[0][0] is False
    as_user(c, ids["A1"], "select public.submit_verification('Shop','Okara Grain Market',%s)",
            [f"{ids['A1']}/cnic_front-3.jpg", f"{ids['A1']}/cnic_back-3.jpg"])         # resubmit after rejection
    s1b = q(c, "select id from public.verification_submissions where agent_id=%s and status='pending'", ids["A1"])[0][0]
    for s in (s1b, s2):
        q(c, "select public.review_submission(%s,%s,true,null)", ids["X"], s)
    assert q(c, "select verified, business_name from public.profiles where id=%s", ids["A1"])[0] == (True, "Shop")
    assert q(c, "select count(*) from public.admin_actions where action like '%%verification'")[0][0] == 3
    st = as_user(c, ids["A1"], "select public.my_agent_status()")[0][0]
    assert st["verified"] and st["submission"]["status"] == "approved"


def test_fr21_22_bidding(db):
    c, ids = db
    L = LISTING["id"]
    fails("BID_BELOW_MINIMUM", q, c, "select public.place_bid(%s,%s,2100)", ids["A1"], L)
    q(c, "select public.place_bid(%s,%s,2300)", ids["A1"], L)
    fails("BID_NOT_HIGHER", q, c, "select public.place_bid(%s,%s,2305)", ids["A2"], L)
    q(c, "select public.place_bid(%s,%s,2350)", ids["A2"], L)
    assert q(c, "select highest_bid, bid_count from public.market_listings where listing_id=%s", L) == [(2350, 2)]
    kinds = q(c, "select user_id, kind from public.notifications")
    assert (ids["F"], "new_bid") in kinds and (ids["A1"], "outbid") in kinds          # FR-28
    fails("permission denied", as_user, c, ids["A1"],
          "insert into public.bids (listing_id, agent_id, amount_per_40kg) values (%s,%s,9999)", L, ids["A1"])
    fails("permission denied", as_user, c, ids["A1"], "select public.place_bid(%s,%s,9999)", ids["A1"], L)
    assert as_user(c, ids["A2"], "select count(*) from public.bids")[0][0] == 1        # own bids only
    fb = as_user(c, ids["F"], "select amount_per_40kg, bidder_label from public.listing_bids(%s)", L)
    assert [r[0] for r in fb] == [2350, 2300] and all(r[1].startswith("Agent ") for r in fb)
    assert as_user(c, ids["F2"], "select count(*) from public.listing_bids(%s)", L)[0][0] == 0


def test_sec04_concurrent_bids(db):
    c, ids = db
    L = LISTING["id"]
    results = []

    def bid(agent):
        cc = conn()
        try:
            q(cc, "select public.place_bid(%s,%s,2500)", ids[agent], L)
            results.append("ok")
        except psycopg.Error as e:
            results.append("BID_NOT_HIGHER" if "BID_NOT_HIGHER" in str(e) else str(e))
        finally:
            cc.close()

    ts = [threading.Thread(target=bid, args=(a,)) for a in ("A1", "A2")]
    [t.start() for t in ts]
    [t.join() for t in ts]
    assert sorted(results) == ["BID_NOT_HIGHER", "ok"], results


DEAL = {}


def test_fr15_23_24_accept(db):
    c, ids = db
    L = LISTING["id"]
    a1_bid = q(c, "select id from public.bids where listing_id=%s and agent_id=%s order by amount_per_40kg desc limit 1",
               L, ids["A1"])[0][0]
    fails("LISTING_NOT_FOUND", q, c, "select public.accept_bid(%s,%s,%s)", ids["F2"], L, a1_bid)
    r = q(c, "select public.accept_bid(%s,%s,%s)", ids["F"], L, a1_bid)[0][0]
    DEAL["id"] = r["deal_id"]
    assert "window_ends_at" in r
    assert q(c, "select status from public.listings where id=%s", L)[0][0] == "in_fulfilment"
    assert q(c, "select count(*) from public.bids where listing_id=%s and status='active'", L)[0][0] == 0   # closed to bids
    assert q(c, "select count(*) from public.market_listings where listing_id=%s", L)[0][0] == 0
    fails("LISTING_NOT_ACTIVE", q, c, "select public.place_bid(%s,%s,9000)", ids["A2"], L)
    as_user(c, ids["F"], "update public.listings set transport_terms='farmer_delivers' where id=%s", L)   # no effect now
    assert q(c, "select transport_terms from public.listings where id=%s", L)[0][0] == "buyer_collects"
    ct = as_user(c, ids["A1"], "select public.deal_contacts(%s)", DEAL["id"])[0][0]
    assert ct["farmer"]["phone"] == "923000000000" and ct["transport_terms"] == "buyer_collects"
    assert as_user(c, ids["A2"], "select public.deal_contacts(%s)", DEAL["id"])[0][0] is None


def test_fr26_uc08_report(db):
    c, ids = db
    L = LISTING["id"]
    fails("DEAL_NOT_FOUND", q, c, "select public.report_non_fulfilment(%s,%s,'x')", ids["F2"], DEAL["id"])
    q(c, "select public.report_non_fulfilment(%s,%s,'agent did not come')", ids["F"], DEAL["id"])
    st, hb, rating = q(c, """select l.status, l.highest_bid, a.rating from public.listings l, public.profiles a
                             where l.id=%s and a.id=%s""", L, ids["A1"])[0]
    assert st == "active" and hb is None and float(rating) == 4.0
    assert q(c, "select count(*) from public.bids where listing_id=%s and status<>'closed'", L)[0][0] == 0   # all earlier bids closed
    assert q(c, "select reason from public.penalties where deal_id=%s", DEAL["id"])[0][0] == "agent did not come"
    fails("AGENT_PENALISED", q, c, "select public.place_bid(%s,%s,2400)", ids["A1"], L)
    fails("duplicate key", q, c, "insert into public.penalties (agent_id, deal_id, suspended_until) values (%s,%s,now())",
          ids["A1"], DEAL["id"])                                                       # at most one penalty per deal


def test_fr25_uc07_complete(db):
    c, ids = db
    L = LISTING["id"]
    q(c, "select public.place_bid(%s,%s,2300)", ids["A2"], L)
    b = q(c, "select id from public.bids where listing_id=%s and status='active'", L)[0][0]
    d = q(c, "select public.accept_bid(%s,%s,%s)", ids["F"], L, b)[0][0]["deal_id"]
    assert q(c, "select public.confirm_deal(%s,%s)", ids["A2"], d)[0][0]["status"] == "in_fulfilment"
    fails("DEAL_NOT_FOUND", q, c, "select public.confirm_deal(%s,%s)", ids["A1"], d)
    assert q(c, "select public.confirm_deal(%s,%s)", ids["F"], d)[0][0]["status"] == "completed"
    assert q(c, "select status from public.listings where id=%s", L)[0][0] == "completed"
    assert q(c, "select farmer_confirmed, agent_confirmed from public.deals where id=%s", d)[0] == (True, True)
    fails("DEAL_CLOSED", q, c, "select public.report_non_fulfilment(%s,%s,'x')", ids["F"], d)


def test_fr27_expiry_fr16_withdraw_fr30_suspend(db):
    c, ids = db
    L2 = new_listing(c, ids["F2"], NEAR, 500, 2000, "farmer_delivers")
    grade(c, ids["F2"], L2, "medium", 6.6)
    price(c, L2, 1794, 2299)
    q(c, "select public.publish_listing(%s,%s)", ids["F2"], L2)
    q(c, "select public.place_bid(%s,%s,2100)", ids["A2"], L2)
    b = q(c, "select id from public.bids where listing_id=%s", L2)[0][0]
    d = q(c, "select public.accept_bid(%s,%s,%s)", ids["F2"], L2, b)[0][0]["deal_id"]
    q(c, "update public.deals set window_ends_at = now() - interval '1 minute' where id=%s", d)
    fails("WINDOW_ENDED", q, c, "select public.confirm_deal(%s,%s)", ids["A2"], d)
    assert q(c, "select public.expire_deals()")[0][0] == 1
    assert q(c, "select status from public.deals where id=%s", d)[0][0] == "expired"
    assert q(c, "select status, highest_bid from public.listings where id=%s", L2)[0] == ("active", None)
    assert q(c, "select count(*) from public.bids where listing_id=%s and status<>'closed'", L2)[0][0] == 0
    # suspension with a duration (UC-14)
    q(c, "select public.place_bid(%s,%s,2100)", ids["A2"], L2)
    fails("BAD_INPUT", q, c, "select public.suspend_account(%s,%s,now() - interval '1 day','x')", ids["X"], ids["A2"])
    q(c, "select public.suspend_account(%s,%s,now() + interval '7 days','fake bids')", ids["X"], ids["A2"])
    assert q(c, "select highest_bid, bid_count from public.listings where id=%s", L2)[0] == (None, 0)
    fails("ACCOUNT_SUSPENDED", q, c, "select public.place_bid(%s,%s,2200)", ids["A2"], L2)
    assert as_user(c, ids["A2"], "select count(*) from public.market_listings")[0][0] == 0
    q(c, "select public.suspend_account(%s,%s,null,'appeal accepted')", ids["X"], ids["A2"])   # lift
    q(c, "select public.place_bid(%s,%s,2100)", ids["A2"], L2)
    q(c, "select public.withdraw_listing(%s,%s)", ids["F2"], L2)
    assert q(c, "select status from public.listings where id=%s", L2)[0][0] == "withdrawn"
    assert q(c, "select count(*) from public.bids where listing_id=%s and status='active'", L2)[0][0] == 0


def test_sec11_admin_log_append_only_and_notifications(db):
    c, ids = db
    assert q(c, "select count(*) from public.admin_actions where action in ('suspend_account','lift_suspension')")[0][0] == 2
    fails("APPEND_ONLY", q, c, "delete from public.admin_actions")
    fails("APPEND_ONLY", q, c, "update public.admin_actions set reason='x'")
    mine = as_user(c, ids["F"], "select count(*) from public.notifications")[0][0]
    assert mine == q(c, "select count(*) from public.notifications where user_id=%s", ids["F"])[0][0] > 0
    as_user(c, ids["F"], "update public.notifications set read_at=now()")
    fails("permission denied", as_user, c, ids["F"], "update public.notifications set kind='x'")
    fails("permission denied", as_user, c, ids["F"], "select public.expire_deals()")


def test_pr03_retention_queries(db):
    c, ids = db
    q(c, "alter table public.listings disable trigger listings_before_write")
    q(c, "update public.listings set updated_at = now() - interval '400 days' where status in ('completed','withdrawn')")
    q(c, "alter table public.listings enable trigger listings_before_write")
    assert len(q(c, "select * from public.expired_sample_images()")) >= 1
    q(c, "update public.verification_submissions set reviewed_at = now() - interval '400 days'")
    assert len(q(c, "select * from public.expired_identity_documents()")) == 3        # 3 reviewed submissions


def test_0006_server_functions_are_server_only(db):
    c, ids = db
    for fn, args in (("srv_user", "(%s)"), ("srv_settings", "()"), ("srv_take_notifications", "(10)")):
        params = (ids["F"],) if args == "(%s)" else ()
        fails("permission denied", as_user, c, ids["F"], f"select public.{fn}{args}", *params)
    with c.transaction():
        q(c, "set local role service_role")
        assert q(c, "select public.srv_settings() ->> 'photos_required'")[0][0] == "3"
        m = q(c, "select public.srv_market_inputs(null, null)")[0][0]
        assert m["market"]["name"] == "Okara" and "stale_days" in m


def test_0007_core_phase_auto_verifies_new_agents(db):
    c, _ = db
    sql = open(os.path.join(os.path.dirname(__file__), "..", "migrations", "0007_core_phase.sql")).read()
    q(c, sql)
    a, f = uuid.uuid4(), uuid.uuid4()
    q(c, "insert into auth.users (id, phone) values (%s, '923009999991'), (%s, '923009999992')", a, f)
    make_profile(c, a, "agent", "Demo agent", "dev-core-a")
    make_profile(c, f, "farmer", "Demo farmer", "dev-core-f")
    assert q(c, "select verified from public.profiles where id = %s", a)[0][0] is True
    assert q(c, "select verified from public.profiles where id = %s", f)[0][0] is False
    q(c, "update public.app_settings set value = '0' where key = 'auto_verify_agents'")     # phase 2
    b = uuid.uuid4()
    q(c, "insert into auth.users (id, phone) values (%s, '923009999993')", b)
    make_profile(c, b, "agent", "Later agent", "dev-core-b")
    assert q(c, "select verified from public.profiles where id = %s", b)[0][0] is False


# ===================================================================== 0008: the app with Supabase alone
def _users(c, n, prefix):
    ids = [uuid.uuid4() for _ in range(n)]
    for i, u in enumerate(ids):
        q(c, "insert into auth.users (id, phone) values (%s, %s)", u, f"9231{prefix}{i:06d}")
    return ids


def test_0008_full_flow_through_app_functions(db):
    c, _ = db
    q(c, "grant usage on schema storage to authenticated; grant select, insert on storage.objects to authenticated")  # as on Supabase
    F, F2, A, X = _users(c, 4, "8")
    for u, role, dev in ((F, "farmer", "r-f"), (F2, "farmer", "r-f2"), (A, "agent", "r-a")):
        make_profile(c, u, role, f"User {role}", dev)
    q(c, "insert into public.profiles (id, role, full_name) values (%s, 'admin', 'Admin 2')", X)
    okara = q(c, "select id from public.markets where name='Okara'")[0][0]

    L = new_listing(c, F)
    # photos: only the farmer, only into <farmer>/<own draft listing>/
    up = "insert into storage.objects (bucket_id, name) values ('grain-photos', %s)"
    as_user(c, F, up, f"{F}/{L}/1.jpg")
    fails("row-level security", as_user, c, F2, up, f"{F2}/{L}/1.jpg")
    fails("row-level security", as_user, c, F2, up, f"{F}/{L}/2.jpg")
    images = json.dumps([{"path": f"{F}/{L}/1.jpg", "captured_at": "2026-12-16T10:00:00Z", "device_model": "SM-A145"}])
    save = """select public.app_save_grade(%s, 'demo-grader', 'good', 9.1, '{"good":0.9,"medium":0.07,"moldy":0.03}',
                                           '{"demo":true}', '[]', %s::jsonb)"""
    fails("BAD_INPUT", as_user, c, F, save, L, json.dumps([{"path": f"{F2}/{L}/1.jpg"}]))      # someone else's path
    fails("LISTING_NOT_FOUND", as_user, c, F2, save.replace("%s::jsonb", "'[{\"path\":\"x\"}]'::jsonb").replace(
        "'[{\"path\":\"x\"}]'", f"'[{{\"path\":\"{F2}/{L}/1.jpg\"}}]'"), L)                     # not his listing
    as_user(c, F, save, L, images)
    fails("ALREADY_GRADED", as_user, c, F, save, L, images)                                     # FR-11
    fails("row-level security", as_user, c, F, up, f"{F}/{L}/9.jpg")                           # no uploads after grading
    inputs = as_user(c, F, "select public.app_market_inputs(%s, %s)", *NEAR)[0][0]
    assert inputs["market"]["name"] == "Okara"
    est = """select public.app_save_price_estimate(%s, %s, null, 2300, 2600, '[]', false, 'price-rules-v1+outlook-v1', '{}')"""
    fails("LISTING_NOT_FOUND", as_user, c, F2, est, L, okara)
    as_user(c, F, est, L, okara)
    fails("permission denied", as_user, c, F, "select public.publish_listing(%s, %s)", F, L)  # the raw function stays server-only
    as_user(c, F, "select public.app_publish_listing(%s)", L)

    # photos are visible to an agent while Active, never to another farmer
    see = "select count(*) from storage.objects where bucket_id='grain-photos' and name=%s"
    assert as_user(c, A, see, f"{F}/{L}/1.jpg")[0][0] == 1
    assert as_user(c, F2, see, f"{F}/{L}/1.jpg")[0][0] == 0
    assert as_user(c, A, "select public.app_photo_paths(%s)", L)[0][0] == [f"{F}/{L}/1.jpg"]

    # verification by the administrator, through the app functions (UC-13)
    paths = [f"{A}/cnic_front-1.jpg", f"{A}/cnic_back-1.jpg"]
    as_user(c, A, "select public.submit_verification('Shop', 'Okara Grain Market', %s)", paths)
    s = q(c, "select id from public.verification_submissions where agent_id=%s", A)[0][0]
    fails("NOT_ADMIN", as_user, c, F, "select public.app_review_submission(%s, true, null)", s)
    fails("BAD_INPUT", as_user, c, X, "select public.app_review_submission(%s, false, '')", s)  # a rejection needs a note
    assert as_user(c, X, "select public.app_review_submission(%s, true, null)", s)[0][0] == "approved"

    # bid, accept, confirm (UC-12, UC-05, UC-07)
    fails("NOT_AN_AGENT", as_user, c, F2, "select public.app_place_bid(%s, 2400)", L)
    b = as_user(c, A, "select public.app_place_bid(%s, 2400)", L)[0][0]
    assert b["highest_bid"] == 2400
    fails("LISTING_NOT_FOUND", as_user, c, F2, "select public.app_accept_bid(%s, %s)", L, b["bid_id"])
    d = as_user(c, F, "select public.app_accept_bid(%s, %s)", L, b["bid_id"])[0][0]
    assert as_user(c, A, "select public.app_confirm_deal(%s)", d["deal_id"])[0][0] == {"status": "in_fulfilment"}
    fails("BAD_INPUT", as_user, c, F, "select public.app_report_non_fulfilment(%s, 'x')", d["deal_id"])
    assert as_user(c, F, "select public.app_confirm_deal(%s)", d["deal_id"])[0][0] == {"status": "completed"}

    # administrator: rate, settings, suspension (FR-30, FR-33, NFR-10, SEC-11)
    fails("NOT_ADMIN", as_user, c, F, "select public.app_add_market_rate('Okara', 2300, 2600, current_date, null)")
    fails("BAD_RATE", as_user, c, X, "select public.app_add_market_rate('Okara', 2300, 2600, current_date + 1, null)")
    as_user(c, X, "select public.app_add_market_rate('Okara', 2300, 2600, current_date, 'expert')")
    assert as_user(c, F, "select public.app_market_inputs(null, null)")[0][0]["rate"]["rate_low"] == 2300
    assert as_user(c, X, "select public.app_set_setting('penalty_days', 7)")[0][0] == {"key": "penalty_days", "value": 7}
    fails("BAD_INPUT", as_user, c, X, "select public.app_set_setting('max_bid', 5)")
    fails("BAD_INPUT", as_user, c, X, "select public.app_set_setting('auto_verify_agents', 1)")  # not an editable rule
    fails("NOT_ADMIN", as_user, c, A, "select public.app_set_setting('penalty_days', 1)")
    as_user(c, X, "select public.app_suspend_account(%s, 7, 'fake bids')", A)
    fails("ACCOUNT_SUSPENDED", as_user, c, A, "select public.app_place_bid(%s, 2500)", L)
    as_user(c, X, "select public.app_lift_suspension(%s, 'appeal accepted')", A)
    assert q(c, "select count(*) from public.admin_actions where admin_id=%s", X)[0][0] == 5   # approve, rate, setting, suspend, lift
    q(c, "update public.app_settings set value='14' where key='penalty_days'")


def test_0009_email_users_kyc_and_market_board(db):
    c, _ = db
    if not q(c, "select 1 from pg_proc where proname='submit_verification_kyc'"):
        pytest.skip("0009 not loaded")
    # test_0007 loads the phase-1 file, which replaces the profile trigger; put 0009 back (it is safe to re-run)
    q(c, open(os.path.join(os.path.dirname(__file__), "..", "migrations", "0009_ui_v3.sql")).read())
    q(c, "grant usage on schema storage to authenticated; grant select, insert on storage.objects to authenticated")
    E, P, X = uuid.uuid4(), uuid.uuid4(), uuid.uuid4()
    q(c, "insert into auth.users (id, phone, email) values (%s, null, 'farmer@example.com')", E)
    q(c, "insert into auth.users (id, phone, email) values (%s, '923009999999', null)", P)
    q(c, "insert into auth.users (id, phone) values (%s, '923009999990')", X)
    q(c, "insert into public.profiles (id, role, full_name) values (%s, 'admin', 'Admin 9')", X)
    ins = "insert into public.profiles (id, role, full_name, device_id, contact_phone) values (%s, %s, 'Email User', %s, %s)"
    fails("CONTACT_PHONE_REQUIRED", as_user, c, E, ins, E, "farmer", "e-dev", None)        # FR-23 needs a number
    fails("profiles_contact_phone_check", as_user, c, E, ins, E, "farmer", "e-dev", "0300 123")
    as_user(c, E, ins, E, "farmer", "e-dev", "+923001234567")
    assert q(c, "select email, phone, contact_phone from public.profiles where id=%s", E)[0] == (
        "farmer@example.com", None, "+923001234567")
    fails("permission denied", as_user, c, E, "update public.profiles set email='x@y.z' where id=%s", E)
    as_user(c, E, """update public.profiles set notification_prefs='{"outbid": false}' where id=%s""", E)
    as_user(c, P, ins, P, "agent", "p-dev", None)                                              # phone users need none

    # FR-17 with the CNIC number
    paths = [f"{P}/cnic_front-1.jpg", f"{P}/cnic_back-1.jpg", f"{P}/selfie-1.jpg"]
    kyc = "select public.submit_verification_kyc('Raza Traders', 'Okara Grain Market', %s, %s)"
    fails("BAD_CNIC", as_user, c, P, kyc, "3520212345671", paths)
    fails("CNIC_REQUIRED", as_user, c, P, kyc, "35202-1234567-1", [f"{P}/selfie-1.jpg", f"{P}/x-1.jpg"])
    fails("NOT_AN_AGENT", as_user, c, E, kyc, "35202-1234567-1", [f"{E}/cnic_front-1.jpg", f"{E}/cnic_back-1.jpg"])
    as_user(c, P, kyc, "35202-1234567-1", paths)
    assert q(c, "select cnic_number, status from public.verification_submissions where agent_id=%s", P)[0] == (
        "35202-1234567-1", "pending")
    fails("ALREADY_SUBMITTED", as_user, c, P, kyc, "35202-1234567-1", paths)

    # insights screen: AMIS history and the board
    for m, d, v in (("Okara", "2026-09-01", 2500), ("Okara", "2026-10-01", 2600), ("Okara", "2026-11-01", 2700),
                    ("Sahiwal", "2026-11-01", 2650)):
        q(c, """insert into public.market_prices (market_id, price_date, price_per_40kg)
                select id, %s, %s from public.markets where name=%s on conflict do nothing""", d, v, m)
    hist = as_user(c, E, "select * from public.market_price_history('Okara', 12)")
    assert len(hist) > 0 and all(r[0] == "Okara" for r in hist)
    assert [float(r[2]) for r in hist][-3:] == [2500, 2600, 2700]
    board = {r[0]: r for r in as_user(c, E, "select market, price, previous from public.market_price_board()")}
    assert float(board["Okara"][1]) == 2700 and float(board["Okara"][2]) == 2600

    # text settings: administrators only, checked values
    fails("NOT_ADMIN", as_user, c, E, "select public.app_set_text_setting('min_app_version', '1.2.0')")
    fails("BAD_INPUT", as_user, c, X, "select public.app_set_text_setting('min_app_version', 'v1')")
    fails("BAD_INPUT", as_user, c, X, "select public.app_set_text_setting('apk_url', 'http://x')")
    fails("BAD_INPUT", as_user, c, X, "select public.app_set_text_setting('anything', 'x')")
    as_user(c, X, "select public.app_set_text_setting('min_app_version', '1.2.0')")
    assert q(c, "select value from public.app_settings where key='min_app_version'")[0][0] == "1.2.0"


def test_0010_one_phone_switch(db):
    c, _ = db
    q(c, open(os.path.join(os.path.dirname(__file__), "..", "migrations", "0009_ui_v3.sql")).read())
    q(c, open(os.path.join(os.path.dirname(__file__), "..", "migrations", "0010_test_device_switch.sql")).read())
    A, B, X = uuid.uuid4(), uuid.uuid4(), uuid.uuid4()
    for i, u in enumerate((A, B, X)):
        q(c, "insert into auth.users (id, phone) values (%s, %s)", u, f"92399900000{i}")
    q(c, "insert into public.profiles (id, role, full_name) values (%s, 'admin', 'Admin 10')", X)
    ins = "insert into public.profiles (id, role, full_name, device_id) values (%s, %s, 'Same Phone', 'one-phone')"
    as_user(c, A, ins, A, "farmer")
    fails("DEVICE_ALREADY_USED", as_user, c, B, ins, B, "agent")                 # FR-04 on by default
    fails("NOT_ADMIN", as_user, c, A, "select public.app_set_setting('one_account_per_phone', 0)")
    fails("BAD_INPUT", as_user, c, X, "select public.app_set_setting('one_account_per_phone', 2)")
    as_user(c, X, "select public.app_set_setting('one_account_per_phone', 0)")
    as_user(c, B, ins, B, "agent")                                                # testing: allowed, not bound
    assert q(c, "select device_id from public.profiles where id=%s", B)[0][0] is None
    as_user(c, X, "select public.app_set_setting('one_account_per_phone', 1)")


def test_0011_farmer_deletes_ungraded_draft_only(db):
    c, _ = db
    q(c, open(os.path.join(os.path.dirname(__file__), "..", "migrations", "0011_draft_delete_fix.sql")).read())
    (F,) = _users(c, 1, "11")
    make_profile(c, F, "farmer", "Draft Farmer", "dev-11")
    L = new_listing(c, F)
    assert as_user(c, F, "delete from public.listings where id=%s returning id", L) == [(L,)]
    G = new_listing(c, F)
    grade(c, F, G)
    assert as_user(c, F, "delete from public.listings where id=%s returning id", G) == []   # graded: kept (FR-11)
