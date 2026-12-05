"""Python FastAPI voting backend — used by vote + result frontends.

POST /api/votes   → enqueue to Redis
GET  /api/scores  → tallies from PostgreSQL
GET  /api/options → Cats / Dogs labels
"""

from __future__ import annotations

import json
import logging
import os
import time
import uuid
from contextlib import asynccontextmanager
from typing import Literal, Optional

import psycopg2
from psycopg2.extras import RealDictCursor
import redis
from fastapi import FastAPI, Header, HTTPException, Response
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse, PlainTextResponse
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Gauge, generate_latest
from pydantic import BaseModel, Field

logging.basicConfig(level=logging.INFO)
logger = logging.getLogger("backend")

OPTION_A = os.getenv("VOTE_OPTION_A", "Cats")
OPTION_B = os.getenv("VOTE_OPTION_B", "Dogs")
REDIS_HOST = os.getenv("REDIS_HOST", "redis")
REDIS_PORT = int(os.getenv("REDIS_PORT", "6379"))
REDIS_PASSWORD = os.getenv("REDIS_PASSWORD") or None
PG = {
    "host": os.getenv("POSTGRES_HOST", "db"),
    "port": int(os.getenv("POSTGRES_PORT", "5432")),
    "dbname": os.getenv("POSTGRES_DB", "votes"),
    "user": os.getenv("POSTGRES_USER", "postgres"),
    "password": os.getenv("POSTGRES_PASSWORD", "postgres"),
}
CORS_ORIGINS = [o.strip() for o in os.getenv("CORS_ORIGINS", "*").split(",") if o.strip()]

VOTES_TOTAL = Counter(
    "backend_votes_submitted_total",
    "Votes accepted by backend",
    ["option"],
)
SCORES_GAUGE = Gauge(
    "backend_votes_current",
    "Current vote totals from PostgreSQL",
    ["option"],
)
TOTAL_GAUGE = Gauge(
    "backend_votes_total",
    "Total votes cast (rows in PostgreSQL votes table)",
)


class VoteIn(BaseModel):
    vote: Literal["a", "b"]
    voter_id: Optional[str] = Field(default=None, alias="voter_id")

    model_config = {"populate_by_name": True}


class VoteOut(BaseModel):
    ok: bool = True
    voter_id: str
    vote: str
    label: str
    message: str


class ScoresOut(BaseModel):
    optionA: str
    optionB: str
    a: int
    b: int
    total: int
    percentA: int
    percentB: int


def get_redis() -> redis.Redis:
    return redis.Redis(
        host=REDIS_HOST,
        port=REDIS_PORT,
        password=REDIS_PASSWORD,
        decode_responses=True,
        socket_connect_timeout=2,
    )


def get_pg():
    return psycopg2.connect(**PG)


def ensure_schema() -> None:
    for attempt in range(1, 31):
        try:
            with get_pg() as conn:
                with conn.cursor() as cur:
                    cur.execute(
                        """
                        CREATE TABLE IF NOT EXISTS votes (
                          id VARCHAR(255) PRIMARY KEY NOT NULL,
                          vote VARCHAR(8) NOT NULL,
                          created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
                          updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
                        );
                        CREATE INDEX IF NOT EXISTS idx_votes_vote ON votes (vote);
                        CREATE OR REPLACE VIEW vote_totals AS
                          SELECT
                            COUNT(*)::int AS total_votes,
                            COUNT(*) FILTER (WHERE vote = 'a')::int AS cats,
                            COUNT(*) FILTER (WHERE vote = 'b')::int AS dogs
                          FROM votes;
                        """
                    )
                conn.commit()
            logger.info("PostgreSQL schema ready")
            return
        except Exception as exc:  # noqa: BLE001
            logger.warning("Waiting for PostgreSQL (%s): %s", attempt, exc)
            time.sleep(2)
    raise RuntimeError("Could not initialize PostgreSQL")


def fetch_scores() -> ScoresOut:
    with get_pg() as conn:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            # Prefer the PostgreSQL vote_totals view when present
            try:
                cur.execute(
                    "SELECT total_votes, cats, dogs FROM vote_totals LIMIT 1"
                )
                row = cur.fetchone() or {}
                a = int(row.get("cats") or 0)
                b = int(row.get("dogs") or 0)
                total = int(row.get("total_votes") or (a + b))
            except Exception:  # noqa: BLE001
                conn.rollback()
                cur.execute(
                    "SELECT vote, COUNT(*)::int AS count FROM votes GROUP BY vote"
                )
                rows = cur.fetchall()
                a = b = 0
                for r in rows:
                    if r["vote"] == "a":
                        a = r["count"]
                    elif r["vote"] == "b":
                        b = r["count"]
                total = a + b
    SCORES_GAUGE.labels(option=OPTION_A).set(a)
    SCORES_GAUGE.labels(option=OPTION_B).set(b)
    TOTAL_GAUGE.set(total)
    return ScoresOut(
        optionA=OPTION_A,
        optionB=OPTION_B,
        a=a,
        b=b,
        total=total,
        percentA=50 if total == 0 else round(a / total * 100),
        percentB=50 if total == 0 else round(b / total * 100),
    )


def api_catalog() -> dict:
    return {
        "service": "voting-backend",
        "runtime": "Python FastAPI",
        "status": "ok",
        "docs": "/docs",
        "endpoints": {
            "GET /": "API catalog",
            "GET /healthz": "Health check",
            "GET /metrics": "Prometheus metrics",
            "GET /api": "API catalog",
            "GET /api/options": "Vote option labels",
            "POST /api/votes": 'Submit vote {"vote":"a"|"b","voter_id":"..."}',
            "POST /api/vote": "Alias of POST /api/votes",
            "GET /api/scores": "Current tallies (from PostgreSQL vote_totals)",
            "GET /api/totals": "Total / Cats / Dogs from PostgreSQL",
        },
        "frontends": {
            "vote": "http://localhost:8080",
            "result": "http://localhost:8081",
        },
    }


@asynccontextmanager
async def lifespan(_app: FastAPI):
    ensure_schema()
    # Prime Prometheus series so Grafana rate() panels are never "No data"
    VOTES_TOTAL.labels(option=OPTION_A)
    VOTES_TOTAL.labels(option=OPTION_B)
    SCORES_GAUGE.labels(option=OPTION_A).set(0)
    SCORES_GAUGE.labels(option=OPTION_B).set(0)
    TOTAL_GAUGE.set(0)
    try:
        fetch_scores()
    except Exception:  # noqa: BLE001
        logger.debug("startup scores refresh skipped", exc_info=True)
    yield


app = FastAPI(
    title="Voting Backend API",
    description="Python FastAPI — Cats vs Dogs votes → Redis → worker → PostgreSQL",
    version="1.0.0",
    lifespan=lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=CORS_ORIGINS if CORS_ORIGINS != ["*"] else ["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


def setup_telemetry() -> None:
    endpoint = os.getenv("OTEL_EXPORTER_OTLP_ENDPOINT", "")
    if not endpoint:
        return
    try:
        from opentelemetry import trace
        from opentelemetry.exporter.otlp.proto.grpc.trace_exporter import (
            OTLPSpanExporter,
        )
        from opentelemetry.instrumentation.fastapi import FastAPIInstrumentor
        from opentelemetry.sdk.resources import Resource
        from opentelemetry.sdk.trace import TracerProvider
        from opentelemetry.sdk.trace.export import BatchSpanProcessor

        resource = Resource.create(
            {
                "service.name": "backend",
                "service.namespace": os.getenv(
                    "OTEL_SERVICE_NAMESPACE", "voting-app"
                ),
            }
        )
        provider = TracerProvider(resource=resource)
        provider.add_span_processor(
            BatchSpanProcessor(OTLPSpanExporter(endpoint=endpoint, insecure=True))
        )
        trace.set_tracer_provider(provider)
        FastAPIInstrumentor.instrument_app(app)
    except Exception as exc:  # noqa: BLE001
        logger.warning("OpenTelemetry disabled: %s", exc)


setup_telemetry()


@app.get("/")
@app.get("/api")
@app.get("/api/")
def root():
    return api_catalog()


@app.get("/healthz")
def healthz():
    errors = []
    try:
        get_redis().ping()
    except Exception as exc:  # noqa: BLE001
        errors.append(f"redis: {exc}")
    try:
        with get_pg() as conn:
            with conn.cursor() as cur:
                cur.execute("SELECT 1")
    except Exception as exc:  # noqa: BLE001
        errors.append(f"postgres: {exc}")
    if errors:
        return JSONResponse(
            status_code=503, content={"status": "degraded", "errors": errors}
        )
    return {"status": "ok"}


@app.get("/metrics")
def metrics():
    # Refresh gauges on scrape so Grafana always sees current tallies
    try:
        fetch_scores()
    except Exception:  # noqa: BLE001
        logger.debug("metrics scrape: could not refresh scores", exc_info=True)
    return Response(content=generate_latest(), media_type=CONTENT_TYPE_LATEST)


@app.get("/api/options")
def options():
    return {"optionA": OPTION_A, "optionB": OPTION_B, "a": "a", "b": "b"}


def _submit_vote(
    body: VoteIn,
    x_voter_id: Optional[str],
    response: Response,
) -> VoteOut:
    voter_id = body.voter_id or x_voter_id or hex(uuid.uuid4().int)[2:18]
    label = OPTION_A if body.vote == "a" else OPTION_B
    try:
        payload = json.dumps({"voter_id": voter_id, "vote": body.vote})
        get_redis().rpush("votes", payload)
        VOTES_TOTAL.labels(option=label).inc()
        logger.info("enqueued vote=%s voter=%s", body.vote, voter_id)
    except Exception as exc:  # noqa: BLE001
        logger.exception("enqueue failed")
        raise HTTPException(
            status_code=503, detail={"error": "queue unavailable", "detail": str(exc)}
        ) from exc

    response.set_cookie("voter_id", voter_id, max_age=60 * 60 * 24 * 365)
    return VoteOut(
        voter_id=voter_id,
        vote=body.vote,
        label=label,
        message=f"Vote recorded for {label}",
    )


@app.post("/api/votes", response_model=VoteOut, status_code=201)
@app.post("/api/vote", response_model=VoteOut, status_code=201)
def create_vote(
    body: VoteIn,
    response: Response,
    x_voter_id: Optional[str] = Header(default=None, alias="X-Voter-Id"),
):
    return _submit_vote(body, x_voter_id, response)


@app.get("/api/scores", response_model=ScoresOut)
def scores():
    try:
        return fetch_scores()
    except Exception as exc:  # noqa: BLE001
        logger.exception("scores failed")
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@app.get("/api/totals")
def totals():
    """Explicit totals from PostgreSQL (vote_totals view)."""
    try:
        s = fetch_scores()
        return {
            "total_votes": s.total,
            "cats": s.a,
            "dogs": s.b,
            "optionA": s.optionA,
            "optionB": s.optionB,
            "source": "postgresql.vote_totals",
        }
    except Exception as exc:  # noqa: BLE001
        logger.exception("totals failed")
        raise HTTPException(status_code=503, detail=str(exc)) from exc


@app.exception_handler(404)
async def not_found(_request, _exc):
    return JSONResponse(
        status_code=404,
        content={
            "error": "not_found",
            "message": "Unknown path. See GET / or /docs for the Python API.",
        },
    )
