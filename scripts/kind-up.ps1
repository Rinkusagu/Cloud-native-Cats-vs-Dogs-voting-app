# Bootstrap Kind cluster, build/load images, deploy with Helm
# Host ports differ from Docker Compose so both stacks can run at once.
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

if (-not (Get-Command helm -ErrorAction SilentlyContinue)) {
  throw "Helm is required. Install: https://helm.sh/docs/intro/install/"
}

Write-Host "==> Creating Kind cluster (1 control-plane + 2 workers) if needed"
$clusters = kind get clusters 2>$null
if ($clusters -notcontains "voting-app") {
  kind create cluster --config kind/cluster.yaml
} else {
  Write-Host "    Cluster 'voting-app' already exists (topology in kind/cluster.yaml)"
  Write-Host "    If ports still conflict with Compose, recreate:"
  Write-Host "      kind delete cluster --name voting-app; .\scripts\kind-up.ps1"
}
Write-Host "==> Nodes"
kubectl get nodes -o wide

Write-Host "==> Building images"
docker build -t voting-app/backend:local ./backend
docker build -t voting-app/vote:local ./vote
docker build -t voting-app/worker:local ./worker
docker build -t voting-app/result:local ./result

Write-Host "==> Loading images into Kind"
kind load docker-image voting-app/backend:local --name voting-app
kind load docker-image voting-app/vote:local --name voting-app
kind load docker-image voting-app/worker:local --name voting-app
kind load docker-image voting-app/result:local --name voting-app

Write-Host "==> Helm lint + deploy (values-local)"
helm lint ./helm/voting-app -f ./helm/voting-app/values-local.yaml
helm upgrade --install voting-app ./helm/voting-app `
  -n voting-app --create-namespace `
  -f ./helm/voting-app/values-local.yaml `
  --wait --timeout 5m

Write-Host @"

=== Kind + Helm stack (separate from Docker Compose) ===
  Vote:       http://localhost:18080
  Results:    http://localhost:18081
  Backend:    http://localhost:18082
  Prometheus: http://localhost:19090
  Grafana:    http://localhost:13000
              → datasource: Prometheus @ http://prometheus:9090 (in-cluster)

Compose keeps: 8080 / 8081 / 8082 / 9090 / 3000

"@
