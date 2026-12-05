"""Cats vs Dogs voting frontend — browser calls backend via /api proxy."""

from __future__ import annotations

import logging
import os
import socket
import uuid

from flask import Flask, make_response, render_template, request
from prometheus_client import CONTENT_TYPE_LATEST, generate_latest
import requests

logging.basicConfig(level=logging.INFO)
logger = logging.getLogger("vote")

OPTION_A = os.getenv("VOTE_OPTION_A", "Cats")
OPTION_B = os.getenv("VOTE_OPTION_B", "Dogs")
BACKEND_URL = os.getenv("BACKEND_URL", "http://backend:8082").rstrip("/")
# Prefer same-origin /api proxy; set BACKEND_PUBLIC_URL to call backend host directly
BACKEND_PUBLIC_URL = os.getenv("BACKEND_PUBLIC_URL", "").rstrip("/")

app = Flask(__name__)
hostname = socket.gethostname()


@app.get("/healthz")
def healthz():
    try:
        r = requests.get(f"{BACKEND_URL}/healthz", timeout=2)
        if r.ok:
            return {"status": "ok", "backend": r.json()}, 200
        return {"status": "degraded", "backend_status": r.status_code}, 503
    except Exception as exc:  # noqa: BLE001
        return {"status": "degraded", "error": str(exc)}, 503


@app.get("/metrics")
def metrics():
    return generate_latest(), 200, {"Content-Type": CONTENT_TYPE_LATEST}


@app.route("/api", defaults={"path": ""}, methods=["GET", "POST", "OPTIONS"])
@app.route("/api/<path:path>", methods=["GET", "POST", "OPTIONS"])
def proxy_api(path: str):
    """Same-origin /api/* → backend /api/* so the browser can use the REST API."""
    suffix = f"/{path}" if path else ""
    url = f"{BACKEND_URL}/api{suffix}"
    if request.query_string:
        url = f"{url}?{request.query_string.decode()}"

    headers = {
        k: v
        for k, v in request.headers
        if k.lower() not in ("host", "content-length")
    }
    try:
        upstream = requests.request(
            method=request.method,
            url=url,
            headers=headers,
            data=request.get_data(),
            cookies=request.cookies,
            timeout=5,
            allow_redirects=False,
        )
    except Exception as exc:  # noqa: BLE001
        logger.exception("backend proxy failed")
        return {"error": "backend unavailable", "detail": str(exc)}, 503

    excluded = {"content-encoding", "content-length", "transfer-encoding", "connection"}
    resp_headers = [
        (k, v) for k, v in upstream.headers.items() if k.lower() not in excluded
    ]
    return upstream.content, upstream.status_code, resp_headers


@app.get("/")
def index():
    voter_id = request.cookies.get("voter_id") or hex(uuid.uuid4().int)[2:18]
    # Empty api_base → browser uses relative /api (proxied). Else hit backend public URL.
    api_base = BACKEND_PUBLIC_URL if BACKEND_PUBLIC_URL else ""
    resp = make_response(
        render_template(
            "index.html",
            option_a=OPTION_A,
            option_b=OPTION_B,
            hostname=hostname,
            api_base=api_base,
            voter_id=voter_id,
        )
    )
    resp.set_cookie("voter_id", voter_id)
    return resp


if __name__ == "__main__":
    port = int(os.getenv("VOTE_PORT", "8080"))
    app.run(host="0.0.0.0", port=port, debug=False)
