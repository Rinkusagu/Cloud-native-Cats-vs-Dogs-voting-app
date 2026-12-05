# Cloud-native Cats vs Dogs voting app

Frontends (vote + result) talk to a **backend API**; the backend enqueues to Redis and reads tallies from PostgreSQL. Worker drains the queue. Stack includes Docker, **Helm**, Kind, Terraform, Argo CD, GitHub Actions, and OTel / Prometheus / Grafana.

## Architecture

```
┌──────────┐   HTTP    ┌─────────────┐     ┌───────┐     ┌──────────┐     ┌────────────┐
│ vote UI  │──────────▶│             │────▶│ Redis │────▶│ worker   │────▶│ PostgreSQL │
└──────────┘           │   backend   │     │ queue │     │ (.NET)   │     │            │
┌──────────┐   HTTP    │   (Python)  │─────│       │     └──────────┘     └─────▲──────┘
│ result UI│──────────▶│             │◀────┴───────┘                           │
└──────────┘           └─────────────┘  GET /api/scores ───────────────────────┘
```

Observability: apps export OTLP traces + Prometheus metrics → Collector / Prometheus → Grafana.

## Safety

| File | Purpose |
|------|---------|
| `.gitignore` | Ignores `.env`, secrets, Terraform state, kubeconfigs |
| `.env.example` | Template only — copy to `.env` locally |
| `helm/.../values-local.yaml` | Local demo secrets only |
| Cloud secrets | Created in-cluster from Terraform — never committed |

Never commit `.env`, `*.tfstate`, `values-secrets.yaml`, or live passwords.

## Quick start (Docker Compose)

```powershell
Copy-Item .env.example .env
.\scripts\compose-up.ps1
```

### URLs — Compose vs Kind (separate; can run together)

| App | Docker Compose | Kind + Helm |
|-----|----------------|-------------|
| Vote | http://localhost:8080 | http://localhost:18080 |
| Results | http://localhost:8081 | http://localhost:18081 |
| Backend API | http://localhost:8082 | http://localhost:18082 |
| Prometheus | http://localhost:9090 | http://localhost:19090 |
| Grafana | http://localhost:3000 | http://localhost:13000 |

| Grafana | Prometheus datasource |
|---------|------------------------|
| Compose `:3000` | Compose service `http://prometheus:9090` |
| Kind `:13000` | In-cluster `http://prometheus:9090` |

**Python FastAPI** backend: `POST /api/votes`, `GET /api/scores`, `GET /api/options`, `GET /healthz`, docs at `/docs`.

## Helm + Kind

Prereqs: Docker, Kind, kubectl, **Helm 3**.

Cluster shape: **1 control-plane + 2 workers** (`kind/cluster.yaml`). Host ports differ from Compose so both stacks can run. If an older Kind cluster still binds 8080/3000, recreate: `kind delete cluster --name voting-app` then `.\scripts\kind-up.ps1`.

```powershell
.\scripts\kind-up.ps1
```

Manual:

```bash
helm upgrade --install voting-app ./helm/voting-app \
  -n voting-app --create-namespace \
  -f ./helm/voting-app/values-local.yaml
```

| Profile | File |
|---------|------|
| Kind / local | `helm/voting-app/values-local.yaml` |
| Cloud migrate | `helm/voting-app/values-cloud.yaml` |

GitOps: install Argo CD (`argocd/install.md`), set `repoURL`, apply `argocd/application.yaml` (Helm + local values).

## CI/CD

`.github/workflows/ci.yml` lints the Helm chart, builds vote / worker / result, and pushes images to GHCR on `main`.

Update image repos in `helm/voting-app/values.yaml` (and cloud values) from `your-org` to your GitHub org/user.

## Cloud migrate (Azure)

Local Kind → AKS + Azure Cache for Redis + Azure Database for PostgreSQL Flexible Server.

```powershell
.\scripts\cloud-migrate.ps1
```

Flow:

1. Terraform provisions AKS, Redis, Postgres (`terraform/environments/cloud`).
2. Patch `helm/voting-app/values-cloud.yaml` with managed hostnames.
3. Create `voting-secrets` in-cluster from Terraform outputs (not committed).
4. Helm install with `values-cloud.yaml` or Argo CD sync `application-cloud.yaml` (in-cluster Redis/Postgres replicas = 0).

## Repo layout

```
backend/       Python FastAPI (REST API → Redis/Postgres)
vote/          Python Flask vote frontend
worker/        .NET 8 background processor
result/        Node.js results frontend
db/            Postgres init SQL
helm/          Helm chart (primary K8s deploy path)
k8s/           Legacy Kustomize (see k8s/README.md)
kind/          Kind cluster config
terraform/     Kind bootstrap + Azure cloud
argocd/        GitOps Applications (Helm)
monitoring/    OTel, Prometheus, Grafana (Compose)
scripts/       compose / kind / migrate helpers
.github/       GitHub Actions CI
```

## Local Terraform (Kind only)

```bash
cd terraform/environments/local
terraform init && terraform apply
```

Then run `scripts/kind-up.ps1` to load images and Helm-deploy.
