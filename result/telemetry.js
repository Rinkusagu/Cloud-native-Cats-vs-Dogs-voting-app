"use strict";

const { NodeSDK } = require("@opentelemetry/sdk-node");
const { OTLPTraceExporter } = require("@opentelemetry/exporter-trace-otlp-grpc");
const { Resource } = require("@opentelemetry/resources");
const {
  SEMRESATTRS_SERVICE_NAME,
  SEMRESATTRS_SERVICE_NAMESPACE,
} = require("@opentelemetry/semantic-conventions");
const { HttpInstrumentation } = require("@opentelemetry/instrumentation-http");
const { ExpressInstrumentation } = require("@opentelemetry/instrumentation-express");

const endpoint = process.env.OTEL_EXPORTER_OTLP_ENDPOINT;

function startTelemetry() {
  if (!endpoint) {
    return;
  }

  const sdk = new NodeSDK({
    resource: new Resource({
      [SEMRESATTRS_SERVICE_NAME]: "result",
      [SEMRESATTRS_SERVICE_NAMESPACE]:
        process.env.OTEL_SERVICE_NAMESPACE || "voting-app",
    }),
    traceExporter: new OTLPTraceExporter({ url: endpoint }),
    instrumentations: [new HttpInstrumentation(), new ExpressInstrumentation()],
  });

  sdk.start();
  process.on("SIGTERM", () => sdk.shutdown().catch(() => {}));
}

module.exports = { startTelemetry };
