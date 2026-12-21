"""The server's per-photo pipeline must give exactly the same decisions as checkpoint6's decide_v2."""
import numpy as np
import pytest

from app.grading.pipeline import Thresholds, combine, grade_photo
from tests import reference_v2 as ref

ROLES = ("verify_good", "verify_medium", "verify_moldy")


def dirichlet(rng, n, k, alpha):
    return rng.dirichlet([alpha] * k, size=n)


@pytest.mark.parametrize("alpha", [0.3, 1.0, 5.0])
def test_matches_checkpoint6_decide_v2(alpha):
    rng = np.random.default_rng(42)
    n = 4000
    p1 = dirichlet(rng, n, 3, alpha)
    qv = rng.uniform(0, 1, size=(n, 3)) ** (1 / alpha)
    pr = dirichlet(rng, n, 3, alpha)
    expected = ref.decide_v2(p1, qv, pr)
    calls_fast = 0
    for i in range(n):
        used = []

        def run(role, x):
            used.append(role)
            if role == "stage1":
                return p1[i]
            if role == "referee":
                return pr[i]
            q = qv[i][ROLES.index(role)]
            return np.array([1 - q, q])

        got = grade_photo(None, run, Thresholds())
        assert got["final"] == expected["final"][i]
        assert got["escalated"] == bool(expected["escalated"][i])
        assert got["low_confidence"] == bool(expected["low_conf"][i])
        assert got["mold_warning"] == bool(expected["mold_warning"][i])
        assert got["confidence"] == pytest.approx(float(expected["confidence"][i]), abs=1e-12)
        assert got["models_run"] == int(expected["models_run"][i]) == len(used)   # lazy: only the models needed
        calls_fast += not got["escalated"]
    assert 0 < calls_fast < n          # both paths were exercised


def test_combine_rules():
    t = Thresholds()
    good = {"final": 0, "probs": [0.9, 0.08, 0.02], "low_confidence": False, "mold_warning": False}
    moldy = {"final": 2, "probs": [0.2, 0.1, 0.7], "low_confidence": False, "mold_warning": False}
    r = combine([good, good, moldy], t)
    assert r["final"] == 0 and r["mold_warning"] and r["photos_disagree"]          # safety flag kept
    assert abs(sum(r["probs"]) - 1) < 1e-12
    r = combine([good, good, good], t)
    assert not r["mold_warning"] and not r["photos_disagree"] and not r["low_confidence"]
    unsure = {"final": 1, "probs": [0.45, 0.5, 0.05], "low_confidence": True, "mold_warning": False}
    assert combine([unsure, good], t)["low_confidence"]
