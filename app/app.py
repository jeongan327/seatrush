"""SeatRush: 캠퍼스 행사 선착순 신청 API.

설계 요점
- 조회(90%)는 Redis 캐시 어사이드(TTL 기본 5초)로 DB 부하를 줄인다(5주차).
- 신청(10%)은 DB 한 줄 UPDATE ... WHERE reserved < capacity 로 원자적으로 처리해 정원 초과를 막는다.
- 같은 학생의 중복 신청은 UNIQUE(event_id, student_hash), 재시도는 Idempotency-Key 로 막는다.
- Redis 가 죽으면 짧은 타임아웃 뒤 일정 시간 캐시를 건너뛰고(서킷 브레이커) DB 로 바로 조회한다.
- /healthz 는 LB 헬스체크용(의존성 없음), /readyz 는 DB·Redis 상태, /metrics 는 Prometheus 지표.
"""

from __future__ import annotations

import hashlib
import json
import logging
import os
import socket
import threading
import time
from dataclasses import dataclass, field

import redis
from flask import Flask, Response, g, jsonify, request
from prometheus_client import (
    CONTENT_TYPE_LATEST,
    CollectorRegistry,
    Counter,
    Histogram,
    generate_latest,
    multiprocess,
)
from sqlalchemy import (
    Column,
    DateTime,
    Integer,
    MetaData,
    String,
    Table,
    UniqueConstraint,
    create_engine,
    func,
    insert,
    select,
    text,
    update,
)
from sqlalchemy.engine import Engine
from sqlalchemy.exc import IntegrityError, SQLAlchemyError
from sqlalchemy.pool import StaticPool

log = logging.getLogger("seatrush")

# ---------------------------------------------------------------------------
# 지표(Prometheus). gunicorn 다중 워커에서는 PROMETHEUS_MULTIPROC_DIR 로 합산한다.
# ---------------------------------------------------------------------------
REQUESTS = Counter(
    "seatrush_http_requests_total", "HTTP requests", ["method", "endpoint", "status"]
)
LATENCY = Histogram(
    "seatrush_http_request_duration_seconds",
    "HTTP request latency",
    ["method", "endpoint"],
    buckets=(0.005, 0.01, 0.025, 0.05, 0.1, 0.2, 0.3, 0.5, 1.0, 2.0, 5.0),
)
CACHE = Counter("seatrush_cache_requests_total", "Cache lookups", ["result"])
RESERVATIONS = Counter("seatrush_reservations_total", "Reservation attempts", ["result"])

# ---------------------------------------------------------------------------
# 스키마
# ---------------------------------------------------------------------------
metadata = MetaData()

events = Table(
    "events",
    metadata,
    Column("id", Integer, primary_key=True, autoincrement=False),
    Column("title", String(200), nullable=False),
    Column("capacity", Integer, nullable=False),
    Column("reserved", Integer, nullable=False, server_default=text("0")),
)

reservations = Table(
    "reservations",
    metadata,
    Column("id", Integer, primary_key=True, autoincrement=True),
    Column("event_id", Integer, nullable=False, index=True),
    Column("student_hash", String(64), nullable=False),
    Column("idempotency_key", String(64), nullable=True, unique=True),
    Column("created_at", DateTime, nullable=False, server_default=func.now()),
    UniqueConstraint("event_id", "student_hash", name="uq_event_student"),
)


def env_bool(name: str, default: bool) -> bool:
    value = os.environ.get(name)
    if value is None:
        return default
    return value.strip().lower() in {"1", "true", "yes", "on"}


@dataclass
class Settings:
    db_url: str = field(default_factory=lambda: os.environ.get("DB_URL", "sqlite+pysqlite:///:memory:"))
    redis_url: str = field(default_factory=lambda: os.environ.get("REDIS_URL", "redis://127.0.0.1:6379/0"))
    cache_enabled: bool = field(default_factory=lambda: env_bool("CACHE_ENABLED", True))
    cache_ttl: int = field(default_factory=lambda: int(os.environ.get("CACHE_TTL", "5")))
    breaker_seconds: float = field(default_factory=lambda: float(os.environ.get("CACHE_BREAKER_SECONDS", "5")))
    instance: str = field(default_factory=lambda: os.environ.get("INSTANCE_NAME") or socket.gethostname())
    version: str = field(default_factory=lambda: os.environ.get("APP_VERSION", "dev"))
    seed_events: str = field(
        default_factory=lambda: os.environ.get(
            "SEED_EVENTS", "Freshman Festival:300,Career Talk:120,Hackathon:80,Concert:500,Book Club:40"
        )
    )


def parse_seed(spec: str) -> list[dict]:
    """'이름:정원,이름:정원' → [{id, title, capacity}] (id 는 1부터 고정)."""
    rows = []
    for idx, item in enumerate([s for s in spec.split(",") if s.strip()], start=1):
        title, _, cap = item.rpartition(":")
        rows.append({"id": idx, "title": title.strip(), "capacity": int(cap), "reserved": 0})
    return rows


def make_engine(url: str) -> Engine:
    if url.startswith("sqlite"):
        return create_engine(url, poolclass=StaticPool, connect_args={"check_same_thread": False})
    return create_engine(
        url,
        pool_size=5,
        max_overflow=5,
        pool_pre_ping=True,
        pool_recycle=280,
        connect_args={"connect_timeout": 3, "read_timeout": 5, "write_timeout": 5},
    )


class Cache:
    """Redis 캐시 어사이드 + 간단한 서킷 브레이커."""

    def __init__(self, client, enabled: bool, ttl: int, breaker_seconds: float):
        self.client = client
        self.enabled = enabled
        self.ttl = ttl
        self.breaker_seconds = breaker_seconds
        self._open_until = 0.0
        self._lock = threading.Lock()

    def _available(self) -> bool:
        return self.enabled and self.client is not None and time.monotonic() >= self._open_until

    def _trip(self) -> None:
        with self._lock:
            self._open_until = time.monotonic() + self.breaker_seconds

    def get(self, key: str):
        if not self.enabled or self.client is None:
            CACHE.labels("bypass").inc()
            return None, "BYPASS"
        if not self._available():
            CACHE.labels("skipped").inc()
            return None, "SKIPPED"
        try:
            raw = self.client.get(key)
        except redis.RedisError:
            CACHE.labels("error").inc()
            self._trip()
            return None, "ERROR"
        if raw is None:
            CACHE.labels("miss").inc()
            return None, "MISS"
        CACHE.labels("hit").inc()
        return json.loads(raw), "HIT"

    def set(self, key: str, value) -> None:
        if not self._available():
            return
        try:
            self.client.set(key, json.dumps(value), ex=self.ttl)
        except redis.RedisError:
            self._trip()

    def delete(self, *keys: str) -> None:
        if not self._available():
            return
        try:
            self.client.delete(*keys)
        except redis.RedisError:
            self._trip()

    def ping(self) -> bool:
        if self.client is None:
            return False
        try:
            return bool(self.client.ping())
        except redis.RedisError:
            return False


def event_view(row) -> dict:
    return {
        "id": row.id,
        "title": row.title,
        "capacity": row.capacity,
        "reserved": row.reserved,
        "remaining": max(row.capacity - row.reserved, 0),
    }


def create_app(settings: Settings | None = None, engine: Engine | None = None, redis_client=None) -> Flask:
    settings = settings or Settings()
    app = Flask(__name__)
    engine = engine or make_engine(settings.db_url)
    if redis_client is None and settings.cache_enabled:
        redis_client = redis.Redis.from_url(
            settings.redis_url,
            socket_timeout=0.2,
            socket_connect_timeout=0.2,
            health_check_interval=10,
        )
    cache = Cache(redis_client, settings.cache_enabled, settings.cache_ttl, settings.breaker_seconds)
    state = {"schema_ready": False}
    schema_lock = threading.Lock()

    app.config["SEATRUSH_ENGINE"] = engine
    app.config["SEATRUSH_CACHE"] = cache

    def ensure_schema() -> None:
        """첫 요청 때 한 번 테이블을 만들고 행사를 넣는다. 여러 web 이 동시에 해도 안전하다."""
        if state["schema_ready"]:
            return
        with schema_lock:
            if state["schema_ready"]:
                return
            metadata.create_all(engine, checkfirst=True)
            for row in parse_seed(settings.seed_events):
                try:
                    with engine.begin() as conn:
                        exists = conn.execute(select(events.c.id).where(events.c.id == row["id"])).first()
                        if not exists:
                            conn.execute(insert(events).values(**row))
                except IntegrityError:
                    pass  # 다른 web 이 먼저 넣었다
            state["schema_ready"] = True

    def endpoint_label() -> str:
        return request.url_rule.rule if request.url_rule else "unmatched"

    @app.before_request
    def _start_timer():
        g.start = time.perf_counter()
        g.cache_status = None
        if request.endpoint not in {"healthz", "metrics"}:
            try:
                ensure_schema()
            except SQLAlchemyError:
                log.exception("schema init failed")
                return jsonify(error="database unavailable"), 503
        return None

    @app.after_request
    def _record(resp: Response):
        ep = endpoint_label()
        if ep != "/metrics":
            elapsed = time.perf_counter() - g.get("start", time.perf_counter())
            LATENCY.labels(request.method, ep).observe(elapsed)
            REQUESTS.labels(request.method, ep, str(resp.status_code)).inc()
        resp.headers["X-Instance"] = settings.instance
        if g.get("cache_status"):
            resp.headers["X-Cache"] = g.cache_status
        return resp

    @app.errorhandler(SQLAlchemyError)
    def _db_error(exc):
        log.warning("database error: %s", exc)
        return jsonify(error="database unavailable"), 503

    # -- 헬스체크 ----------------------------------------------------------
    @app.get("/healthz")
    def healthz():
        return jsonify(status="ok", instance=settings.instance, version=settings.version)

    @app.get("/readyz")
    def readyz():
        db_ok = True
        try:
            with engine.connect() as conn:
                conn.execute(text("SELECT 1"))
        except SQLAlchemyError:
            db_ok = False
        cache_ok = cache.ping() if settings.cache_enabled else None
        body = {"db": db_ok, "cache": cache_ok, "instance": settings.instance}
        return jsonify(body), (200 if db_ok else 503)

    @app.get("/")
    def index():
        return jsonify(service="SeatRush", instance=settings.instance, version=settings.version)

    # -- 조회(캐시 어사이드) -------------------------------------------------
    @app.get("/api/events")
    def list_events():
        data, status = cache.get("events:all")
        if data is None:
            with engine.connect() as conn:
                rows = conn.execute(select(events).order_by(events.c.id)).all()
            data = [event_view(r) for r in rows]
            cache.set("events:all", data)
        g.cache_status = status
        return jsonify(events=data)

    @app.get("/api/events/<int:event_id>")
    def get_event(event_id: int):
        key = f"event:{event_id}"
        data, status = cache.get(key)
        if data is None:
            with engine.connect() as conn:
                row = conn.execute(select(events).where(events.c.id == event_id)).first()
            if row is None:
                g.cache_status = status
                return jsonify(error="event not found"), 404
            data = event_view(row)
            cache.set(key, data)
        g.cache_status = status
        return jsonify(data)

    # -- 신청 ----------------------------------------------------------------
    @app.post("/api/events/<int:event_id>/reservations")
    def reserve(event_id: int):
        body = request.get_json(silent=True) or {}
        student_id = str(body.get("student_id", "")).strip()
        if not student_id:
            RESERVATIONS.labels("invalid").inc()
            return jsonify(error="student_id is required"), 400
        idem_key = (request.headers.get("Idempotency-Key") or body.get("idempotency_key") or "").strip()[:64] or None
        student_hash = hashlib.sha256(student_id.encode()).hexdigest()

        def existing_by_key(conn):
            if not idem_key:
                return None
            return conn.execute(
                select(reservations).where(reservations.c.idempotency_key == idem_key)
            ).first()

        with engine.connect() as conn:
            prior = existing_by_key(conn)
        if prior is not None:
            RESERVATIONS.labels("replayed").inc()
            return jsonify(reservation_id=prior.id, event_id=prior.event_id, replayed=True), 200

        try:
            with engine.begin() as conn:
                result = conn.execute(
                    update(events)
                    .where(events.c.id == event_id, events.c.reserved < events.c.capacity)
                    .values(reserved=events.c.reserved + 1)
                )
                if result.rowcount == 0:
                    found = conn.execute(select(events.c.id).where(events.c.id == event_id)).first()
                    if found is None:
                        RESERVATIONS.labels("not_found").inc()
                        return jsonify(error="event not found"), 404
                    RESERVATIONS.labels("sold_out").inc()
                    return jsonify(error="sold out"), 409
                ins = conn.execute(
                    insert(reservations).values(
                        event_id=event_id, student_hash=student_hash, idempotency_key=idem_key
                    )
                )
                new_id = ins.inserted_primary_key[0]
        except IntegrityError:
            # 같은 학생의 중복 신청이거나, 같은 Idempotency-Key 가 동시에 들어왔다. 트랜잭션은 롤백됐다.
            with engine.connect() as conn:
                prior = existing_by_key(conn)
            if prior is not None:
                RESERVATIONS.labels("replayed").inc()
                return jsonify(reservation_id=prior.id, event_id=prior.event_id, replayed=True), 200
            RESERVATIONS.labels("duplicate").inc()
            return jsonify(error="already reserved"), 409

        cache.delete("events:all", f"event:{event_id}")
        RESERVATIONS.labels("ok").inc()
        return jsonify(reservation_id=new_id, event_id=event_id), 201

    # -- 정합성 확인(정원 초과 여부) ------------------------------------------
    @app.get("/api/stats")
    def stats():
        with engine.connect() as conn:
            rows = conn.execute(select(events).order_by(events.c.id)).all()
            counts = dict(
                conn.execute(
                    select(reservations.c.event_id, func.count()).group_by(reservations.c.event_id)
                ).all()
            )
        out = []
        for r in rows:
            booked = int(counts.get(r.id, 0))
            out.append(
                {
                    "id": r.id,
                    "capacity": r.capacity,
                    "reserved_counter": r.reserved,
                    "reservation_rows": booked,
                    "oversold": booked > r.capacity or r.reserved > r.capacity,
                    "consistent": booked == r.reserved,
                }
            )
        return jsonify(events=out, oversold=any(e["oversold"] for e in out))

    # -- 지표 ----------------------------------------------------------------
    @app.get("/metrics")
    def metrics():
        if os.environ.get("PROMETHEUS_MULTIPROC_DIR"):
            registry = CollectorRegistry()
            multiprocess.MultiProcessCollector(registry)
            payload = generate_latest(registry)
        else:
            payload = generate_latest()
        return Response(payload, mimetype=CONTENT_TYPE_LATEST)

    return app
