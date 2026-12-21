"""
The same end-to-end API tests, with the server reaching the database over HTTPS (DB_MODE=rest), as it does on
a Hugging Face Space. PostgREST is stood in by a small handler that does what PostgREST does for
POST /rest/v1/rpc/<function>: looks up the function's argument types, casts the JSON values to them, runs the
function as service_role, and returns the result as JSON (errors as {"code", "message"} with status 400).
"""
import json

import httpx
import psycopg
import pytest

import test_api
from test_api import *  # noqa: F401,F403  (the tests themselves)


class FakePostgrest:
    def __init__(self, db_url: str):
        self.db_url = db_url
        self.calls = []

    def __call__(self, request: httpx.Request) -> httpx.Response:
        assert request.url.path.startswith("/rest/v1/rpc/")
        assert request.headers["apikey"] == "sb_secret_test"              # the service key, never a user token
        fn = request.url.path.rsplit("/", 1)[-1]
        args = json.loads(request.content or b"{}")
        self.calls.append(fn)
        with psycopg.connect(self.db_url) as c:
            sig = c.execute("""select p.proargnames, array(select format_type(t, null) from unnest(p.proargtypes) t),
                                      p.prorettype::regtype::text
                               from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                               where n.nspname = 'public' and p.proname = %s""", (fn,)).fetchall()
            if len(sig) != 1:
                return httpx.Response(404, json={"code": "PGRST202", "message": f"no function {fn}"})
            names, types, ret = sig[0]
            types = dict(zip(names or [], types))
            marks, values = [], []
            for k, v in args.items():
                if k not in types:
                    return httpx.Response(404, json={"code": "PGRST202", "message": f"{fn} has no argument {k}"})
                t = types[k]
                if t in ("jsonb", "json"):
                    marks.append(f"{k} => %s::{t}"); values.append(json.dumps(v))
                elif v is None:
                    marks.append(f"{k} => null::{t}")
                else:
                    marks.append(f"{k} => %s::{t}"); values.append(v)
            call = f"public.{fn}({', '.join(marks)})"
            try:
                with c.transaction():
                    c.execute("set local role service_role")
                    c.execute("set local search_path = public, extensions")
                    if ret == "void":
                        c.execute(f"select {call}", values)
                        return httpx.Response(204)
                    v = c.execute(f"select to_jsonb({call})", values).fetchone()[0]
            except psycopg.Error as e:
                return httpx.Response(400, json={"code": e.sqlstate, "message": e.diag.message_primary})
        return httpx.Response(200, content=json.dumps(v))


@pytest.fixture(scope="module")
def client(tmp_path_factory, monkeypatch_module):
    gen = test_api.make_client(tmp_path_factory)                    # build the database and the app as before
    tc = next(gen)
    from app import db
    from app.config import get_settings
    fake = FakePostgrest(tc.db_url)
    monkeypatch_module.setenv("DB_MODE", "rest")
    monkeypatch_module.setenv("SUPABASE_URL", "https://project.supabase.co")
    monkeypatch_module.setenv("SUPABASE_SERVICE_KEY", "sb_secret_test")
    get_settings.cache_clear()
    db.close_pool()
    db._http = httpx.Client(transport=httpx.MockTransport(fake))
    tc.fake = fake
    yield tc
    db._http = None
    monkeypatch_module.delenv("DB_MODE")
    get_settings.cache_clear()
    try:
        next(gen)
    except StopIteration:
        pass


@pytest.fixture(scope="module")
def monkeypatch_module():
    mp = pytest.MonkeyPatch()
    yield mp
    mp.undo()


def test_rest_mode_was_used(client, world):
    client.get("/config", headers=test_api.H(world["F"]))
    assert {"srv_user", "srv_settings"} <= set(client.fake.calls)
