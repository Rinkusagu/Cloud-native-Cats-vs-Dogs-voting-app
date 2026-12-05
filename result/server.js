"use strict";

const { startTelemetry } = require("./telemetry");
startTelemetry();

const express = require("express");
const http = require("http");
const path = require("path");
const client = require("prom-client");

const PORT = parseInt(process.env.RESULT_PORT || "8081", 10);
const BACKEND_URL = (process.env.BACKEND_URL || "http://backend:8082").replace(
  /\/$/,
  ""
);

const register = new client.Registry();
client.collectDefaultMetrics({ register });
const resultsGauge = new client.Gauge({
  name: "result_votes_current",
  help: "Current vote totals (from backend API)",
  labelNames: ["option"],
  registers: [register],
});

const app = express();
const server = http.createServer(app);

app.use(express.static(path.join(__dirname, "public")));

app.get("/healthz", async (_req, res) => {
  try {
    const r = await fetch(`${BACKEND_URL}/healthz`);
    const body = await r.json();
    if (!r.ok) {
      return res.status(503).json({ status: "degraded", backend: body });
    }
    res.json({ status: "ok", backend: body });
  } catch (err) {
    res.status(503).json({ status: "degraded", error: String(err.message) });
  }
});

app.get("/metrics", async (_req, res) => {
  try {
    const r = await fetch(`${BACKEND_URL}/api/scores`);
    if (r.ok) {
      const scores = await r.json();
      if (scores.optionA) resultsGauge.set({ option: scores.optionA }, scores.a || 0);
      if (scores.optionB) resultsGauge.set({ option: scores.optionB }, scores.b || 0);
    }
  } catch {
    // ignore
  }
  res.set("Content-Type", register.contentType);
  res.end(await register.metrics());
});

/** Same-origin proxy so the browser can call GET /api/scores */
app.all("/api/*", async (req, res) => {
  try {
    const pathAndQuery = req.originalUrl.replace(/^\/api/, "") || "/";
    const url = `${BACKEND_URL}/api${pathAndQuery}`;
    const upstream = await fetch(url, {
      method: req.method,
      headers: { Accept: "application/json" },
    });
    const text = await upstream.text();
    res.status(upstream.status);
    res.type(upstream.headers.get("content-type") || "application/json");
    res.send(text);
  } catch (err) {
    res
      .status(503)
      .json({ error: "backend unavailable", detail: String(err.message) });
  }
});

server.listen(PORT, () => {
  console.log(`result frontend on :${PORT} — browser uses /api → ${BACKEND_URL}`);
});
