"""SeatRush 앱 단위 테스트. 실제 MariaDB·Redis 대신 SQLite(메모리)와 fakeredis 를 쓴다.

정원 초과(동시성) 검사는 MariaDB 의 행 잠금에 의존하므로 실제 환경에서
tests/load/spike.js + scripts/check-oversell.sh 로 확인한다.
"""

import os
import sys

import fakeredis
import pytest
import redis

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from app import Settings, create_app, make_engine, parse_seed  # noqa: E402


def build(seed="Small Event:2,Big Event:100", cache_enabled=True, redis_client=None):
    settings = Settings(
        db_url="sqlite+pysqlite:///:memory:",
        cache_enabled=cache_enabled,
        cache_ttl=5,
        breaker_seconds=5,
        instance="test-web",
        version="test",
        seed_events=seed,
    )
    engine = make_engine(settings.db_url)
    if redis_client is None and cache_enabled:
        redis_client = fakeredis.FakeRedis()
    app = create_app(settings, engine=engine, redis_client=redis_client)
    return app.test_client()


@pytest.fixture()
def client():
    return build()


def test_parse_seed():
    rows = parse_seed("A:10, B C:20")
    assert rows[0] == {"id": 1, "title": "A", "capacity": 10, "reserved": 0}
    assert rows[1]["title"] == "B C" and rows[1]["capacity"] == 20


def test_healthz_has_instance_header(client):
    resp = client.get("/healthz")
    assert resp.status_code == 200
    assert resp.headers["X-Instance"] == "test-web"


def test_events_are_seeded_and_cached(client):
    first = client.get("/api/events")
    assert first.status_code == 200
    assert len(first.get_json()["events"]) == 2
    assert first.headers["X-Cache"] == "MISS"
    second = client.get("/api/events")
    assert second.headers["X-Cache"] == "HIT"


def test_reservation_and_duplicate(client):
    ok = client.post("/api/events/2/reservations", json={"student_id": "S-1"})
    assert ok.status_code == 201
    dup = client.post("/api/events/2/reservations", json={"student_id": "S-1"})
    assert dup.status_code == 409
    assert dup.get_json()["error"] == "already reserved"


def test_sold_out_never_oversells(client):
    codes = [client.post("/api/events/1/reservations", json={"student_id": f"S-{i}"}).status_code for i in range(5)]
    assert codes.count(201) == 2
    assert codes.count(409) == 3
    stats = client.get("/api/stats").get_json()
    assert stats["oversold"] is False
    event1 = stats["events"][0]
    assert event1["reservation_rows"] == 2 and event1["consistent"] is True


def test_idempotency_key_replays_same_reservation(client):
    headers = {"Idempotency-Key": "abc-123"}
    first = client.post("/api/events/2/reservations", json={"student_id": "S-9"}, headers=headers)
    again = client.post("/api/events/2/reservations", json={"student_id": "S-9"}, headers=headers)
    assert first.status_code == 201
    assert again.status_code == 200
    assert again.get_json()["replayed"] is True
    assert again.get_json()["reservation_id"] == first.get_json()["reservation_id"]


def test_reservation_invalidates_cache(client):
    client.get("/api/events/2")
    assert client.get("/api/events/2").headers["X-Cache"] == "HIT"
    client.post("/api/events/2/reservations", json={"student_id": "S-2"})
    after = client.get("/api/events/2")
    assert after.headers["X-Cache"] == "MISS"
    assert after.get_json()["reserved"] == 1


def test_missing_student_and_event(client):
    assert client.post("/api/events/2/reservations", json={}).status_code == 400
    assert client.get("/api/events/999").status_code == 404
    assert client.post("/api/events/999/reservations", json={"student_id": "x"}).status_code == 404


def test_cache_disabled_bypasses(client):
    c = build(cache_enabled=False)
    resp = c.get("/api/events")
    assert resp.status_code == 200
    assert resp.headers["X-Cache"] == "BYPASS"


def test_redis_down_falls_back_to_db_and_trips_breaker():
    dead = redis.Redis(host="127.0.0.1", port=1, socket_timeout=0.05, socket_connect_timeout=0.05)
    c = build(redis_client=dead)
    first = c.get("/api/events")
    assert first.status_code == 200
    assert first.headers["X-Cache"] == "ERROR"
    second = c.get("/api/events")
    assert second.status_code == 200
    assert second.headers["X-Cache"] == "SKIPPED"
    ready = c.get("/readyz").get_json()
    assert ready["db"] is True and ready["cache"] is False


def test_metrics_exposed(client):
    client.get("/api/events")
    body = client.get("/metrics").get_data(as_text=True)
    assert "seatrush_http_requests_total" in body
    assert "seatrush_cache_requests_total" in body
