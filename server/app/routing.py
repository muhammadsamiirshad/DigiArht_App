"""
Road distance for the transport cost estimate (FR-20). Behind one function so the provider
can be swapped (ACD-10). If Google cannot be reached, a straight-line distance x 1.3 is used
and the answer is marked approximate.
"""
from __future__ import annotations

import math
from functools import lru_cache

import httpx

from .config import get_settings

ROAD_FACTOR = 1.3


def haversine_km(a: tuple[float, float], b: tuple[float, float]) -> float:
    lat1, lon1, lat2, lon2 = map(math.radians, (*a, *b))
    h = math.sin((lat2 - lat1) / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin((lon2 - lon1) / 2) ** 2
    return 6371.0 * 2 * math.asin(math.sqrt(h))


@lru_cache(maxsize=2048)
def _google_km(o: tuple[float, float], d: tuple[float, float]) -> float | None:
    s = get_settings()
    try:
        r = httpx.post(
            "https://routes.googleapis.com/directions/v2:computeRoutes", timeout=8,
            headers={"X-Goog-Api-Key": s.google_maps_server_key, "X-Goog-FieldMask": "routes.distanceMeters"},
            json={"origin": {"location": {"latLng": {"latitude": o[0], "longitude": o[1]}}},
                  "destination": {"location": {"latLng": {"latitude": d[0], "longitude": d[1]}}},
                  "travelMode": "DRIVE"})
        r.raise_for_status()
        routes = r.json().get("routes") or []
        return routes[0]["distanceMeters"] / 1000.0 if routes else None
    except Exception:
        return None


def road_distance_km(origin: tuple[float, float], dest: tuple[float, float]) -> tuple[float, str, bool]:
    """-> (km, provider, approximate)"""
    s = get_settings()
    o = (round(origin[0], 4), round(origin[1], 4))
    d = (round(dest[0], 4), round(dest[1], 4))
    if s.routing_provider == "google" and s.google_maps_server_key:
        km = _google_km(o, d)
        if km is not None:
            return round(km, 1), "google", False
    return round(haversine_km(o, d) * ROAD_FACTOR, 1), "straight_line", True
