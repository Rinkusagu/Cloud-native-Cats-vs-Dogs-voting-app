#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

command -v helm >/dev/null || { echo "Helm is required: https://helm.sh/docs/intro/install/"; exit 1; }

echo "==> Creating Kind cluster (1 control-plane + 2 workers) if needed"
if ! kind get clusters 2>/dev/null | grep -qx voting-app; then
  kind create cluster --config kind/cluster.yaml
else
  echo "    Cluster 'voting-app' already exists (topology in kind/cluster.yaml)"
  echo "    If ports still conflict with Compose, recreate:"
  echo "      kind delete cluster --name voting-app && ./scripts/kind-up.sh"
fi
echo "==> Nodes"
kubectl get nodes -o wide

echo "==> Building images"
docker build -t voting-app/backend:local ./backend
docker build -t voting-app/vote:local ./vote
docker build -t voting-app/worker:local ./worker
docker build -t voting-app/result:local ./result

echo "==> Loading images into Kind"
kind load docker-image voting-app/backend:local --name voting-app
kind load docker-image voting-app/vote:local --name voting-app
kind load docker-image voting-app/worker:local --name voting-app
kind load docker-image voting-app/result:local --name voting-app

echo "==> Helm lint + deploy (values-local)"
helm lint ./helm/voting-app -f ./helm/voting-app/values-local.yaml
helm upgrade --install voting-app ./helm/voting-app \
  -n voting-app --create-namespace \
  -f ./helm/voting-app/values-local.yaml \
  --wait --timeout 5m

cat <<'EOF'

=== Kind + Helm stack (separate from Docker Compose) ===
  Vote:       http://localhost:18080
  Results:    http://localhost:18081
  Backend:    http://localhost:18082
  Prometheus: http://localhost:19090
  Grafana:    http://localhost:13000
              → datasource: Prometheus @ http://prometheus:9090 (in-cluster)

Compose keeps: 8080 / 8081 / 8082 / 9090 / 3000

EOF
