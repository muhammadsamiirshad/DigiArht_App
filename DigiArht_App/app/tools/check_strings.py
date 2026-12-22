"""Checks that every text key the app uses exists in both strings_en.dart and strings_ur.dart,
and that both files have the same keys and the same {placeholders}.   python tools/check_strings.py"""
import re
import sys
from pathlib import Path

LIB = Path(__file__).resolve().parent.parent / "lib"
MIGRATIONS = Path(__file__).resolve().parents[2] / "supabase" / "migrations"


PAIR = re.compile(r"'([a-zA-Z0-9_]+)':\s*(?:'((?:[^'\\]|\\.)*)'|\"((?:[^\"\\]|\\.)*)\")")


def keys(path):
    """key -> text, from a Dart map literal."""
    return {k: a or b for k, a, b in PAIR.findall(path.read_text(encoding="utf-8"))}


en, ur = keys(LIB / "l10n/strings_en.dart"), keys(LIB / "l10n/strings_ur.dart")
problems = []
for k in sorted(set(en) ^ set(ur)):
    problems.append(f"only in {'en' if k in en else 'ur'}: {k}")
for k in sorted(set(en) & set(ur)):
    pe, pu = set(re.findall(r"\{(\w+)\}", en[k])), set(re.findall(r"\{(\w+)\}", ur[k]))
    if pe != pu:
        problems.append(f"placeholders differ for {k}: en {pe} ur {pu}")

src = "\n".join(p.read_text(encoding="utf-8") for p in LIB.rglob("*.dart") if "l10n" not in p.parts)
used = set(re.findall(r"tr\('([a-zA-Z0-9_]+)'", src))
# keys built at run time
dynamic = {
    "status_": ["draft", "active", "in_fulfilment", "completed", "withdrawn"],
    "transport_": ["buyer_collects", "farmer_delivers"],
    "photo_": ["too_small", "too_dark", "too_bright", "blurred", "unreadable"],
    "note_": ["reference_only"],
    "deal_status_": ["in_fulfilment", "completed", "failed", "expired"],
    "bid_status_": ["active", "accepted", "closed"],
    "grade_": ["good", "medium", "moldy"],
    "vstatus_": ["not_submitted", "pending", "approved", "rejected"],
    "doc_": ["cnic_front", "cnic_back", "license", "shop"],
    "": ["farmer", "agent", "admin"],
}
for pre, vals in dynamic.items():
    used |= {pre + v for v in vals}
kinds = ["new_bid", "outbid", "bid_accepted", "deal_started", "listing_closed", "deal_confirmed_by_other",
         "deal_completed", "penalty", "listing_reopened", "deal_expired", "verification_approved",
         "verification_rejected"]
used |= {f"n_{k}_{p}" for k in kinds for p in ("title", "body")}
# error codes: raised by the database functions (_fail('CODE')) and by the app (ApiException('CODE'))
sql = "\n".join(p.read_text(encoding="utf-8") for p in MIGRATIONS.glob("*.sql"))
db_codes = set(re.findall(r"_fail\('([A-Z_]+)'", sql)) - {"APPEND_ONLY"}
app_codes = set(re.findall(r"ApiException\('([A-Z_]+)'", src))
app_codes |= set(re.findall(r"LocationException\('([A-Z_]+)'", src))
app_codes |= {"NETWORK_OFFLINE", "NETWORK_TIMEOUT", "SERVER_ERROR", "LOCATION_OFF", "LOCATION_DENIED", "NO_MARKET_DATA"}
used |= {f"err_{c}" for c in db_codes | app_codes}
for k in sorted(used - set(en)):
    problems.append(f"used but missing: {k}")
unused = sorted(set(en) - used)
print(f"{len(en)} keys en, {len(ur)} keys ur, {len(used)} used")
if unused:
    print("defined but not used (harmless):", ", ".join(unused))
if problems:
    print("\n".join(problems))
    sys.exit(1)
print("strings OK")
