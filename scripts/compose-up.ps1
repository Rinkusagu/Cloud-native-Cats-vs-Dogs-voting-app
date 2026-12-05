$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

if (-not (Test-Path .env)) {
  Copy-Item .env.example .env
  Write-Host "Created .env from .env.example — change passwords before sharing."
}

docker compose up --build -d
Write-Host @"

=== Docker Compose stack (separate from Kind) ===
  Vote:       http://localhost:8080
  Results:    http://localhost:8081
  Backend:    http://localhost:8082
  Prometheus: http://localhost:9090
  Grafana:    http://localhost:3000
              → datasource: Prometheus @ http://prometheus:9090 (compose network)

Kind uses different host ports (18080 / 13000 / 19090) so both can run together.

"@
