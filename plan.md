# Plan: Scripting, Docker Compose & Kubernetes (Helm)

**Kubernetes rule:** all cluster deploys use **Helm** (`helm/voting-app`). Do not use Kustomize for new work. Kind, Argo CD, and cloud migrate all target the Helm chart.

**Cluster topology:** **1 control-plane + 2 worker nodes** (Kind: `kind/cluster.yaml`; Azure: AKS managed control plane + `node_count = 2`).

**Grafana / ports:** Compose and Kind are **separate stacks**. Compose Grafana `:3000` → Compose Prometheus. Kind Grafana `:13000` → in-cluster Prometheus. Kind host ports use `18xxx` / `13xxx` / `19xxx` so they do not clash with Compose `8080` / `3000` / `9090`.

```
Local Compose  →  Kind + Helm (values-local)  →  Argo CD Helm  →  Cloud Helm (values-cloud)
```

**App flow:** `vote` / `result` frontends → **`backend` API** → Redis / PostgreSQL (worker drains queue).

---

## Part A — Docker Compose & scripting

Local-first path before Kind / Helm / cloud migrate.

### Goals

1. One-command bring-up / tear-down of the full stack via Compose.
2. Cross-platform scripts (PowerShell + bash) with the same behavior.
3. Secrets only via `.env` (from `.env.example`); never commit real credentials.
4. Smoke-test the vote → Redis → worker → Postgres → result path after start.
5. Keep Compose env/service names aligned with Helm (`redis`, `db`, `vote`, `worker`, `result`).

### Compose services (`docker-compose.yml`)

| Service | Role | Host ports |
|---------|------|------------|
| `vote` | Python UI → Redis queue | `8080` |
| `redis` | In-memory vote queue | `6379` |
| `worker` | .NET processor → Postgres | (metrics internal) |
| `db` | PostgreSQL | `5432` |
| `result` | Node.js live results | `8081` |
| `otel-collector` | OTLP receiver | `4317`, `4318`, `8889` |
| `prometheus` | Metrics scrape | `9090` |
| `grafana` | Dashboards | `3000` |

### Scripts

| Script | Purpose |
|--------|---------|
| `scripts/compose-up.ps1` / `.sh` | `.env` bootstrap → `docker compose up --build -d` + health wait |
| `scripts/compose-down.ps1` / `.sh` | Stop stack; optional volume wipe |
| `scripts/compose-smoke.ps1` / `.sh` | Health + vote + scores check |
| `scripts/kind-up.ps1` / `.sh` | Kind cluster + load images + **Helm** install |
| `scripts/cloud-migrate.ps1` / `.sh` | Terraform cloud + **Helm** / Argo CD checklist |

*(Add missing compose-up.sh / down / smoke per checklist below.)*

### Compose checklist

- [ ] Add `compose-up.sh` (parity with `.ps1`)
- [ ] Add `compose-down.ps1` + `.sh`
- [ ] Add `compose-smoke.ps1` + `.sh`
- [ ] Health wait in `compose-up.*`
- [ ] Optional Compose `observability` profile
- [ ] README quick start points at these scripts

---

## Part B — Kubernetes with Helm (canonical)

### Chart location

```
helm/voting-app/
  Chart.yaml
  values.yaml           # defaults
  values-local.yaml     # Kind: local images, demo secrets
  values-cloud.yaml     # AKS: managed Redis/Postgres, replicas 0 for in-cluster data
  templates/            # Deployments, Services, ConfigMap, Secret (opt), monitoring
```

### How to deploy

**Kind (local K8s):**
```powershell
.\scripts\kind-up.ps1
# → helm upgrade --install voting-app ./helm/voting-app -f values-local.yaml
```

**Manual Helm:**
```bash
helm upgrade --install voting-app ./helm/voting-app \
  -n voting-app --create-namespace \
  -f ./helm/voting-app/values-local.yaml
```

**GitOps (Argo CD):**
- `argocd/application.yaml` → Helm + `values-local.yaml`
- `argocd/application-cloud.yaml` → Helm + `values-cloud.yaml`

**Cloud migrate:**
1. Terraform (`terraform/environments/cloud`) → AKS + managed Redis/Postgres  
2. Patch hosts in `values-cloud.yaml`  
3. Create `voting-secrets` in-cluster (not in Git)  
4. `helm upgrade ... -f values-cloud.yaml` or sync Argo CD cloud app  

### Values map

| Environment | Values file | Images | Secrets | Data plane |
|-------------|-------------|--------|---------|------------|
| Kind | `values-local.yaml` | `voting-app/*:local`, `pullPolicy: Never` | Chart creates demo Secret | In-cluster Redis + Postgres |
| Cloud | `values-cloud.yaml` | GHCR tags | External Secret only | Managed hosts; Redis/DB replicas `0` |

### Kustomize (`k8s/`)

**Legacy / reference only.** Not used by scripts or Argo CD. Prefer Helm templates + values for all changes. See `k8s/README.md`.

### Helm checklist

- [x] Chart + templates for vote, worker, result, redis, db, monitoring
- [x] `values-local.yaml` / `values-cloud.yaml`
- [x] Kind scripts use Helm
- [x] Argo CD Applications use Helm
- [x] CI `helm lint` + `helm template`
- [ ] Optional: package/push chart to GHCR OCI
- [ ] Optional: image digests / CI bump of `values*.yaml` tags on release

---

## Promote flow

```mermaid
flowchart LR
  A[compose-up] --> B[compose-smoke]
  B --> C[kind-up / Helm local]
  C --> D[Argo CD Helm sync]
  D --> E[cloud-migrate + values-cloud]
```

## Env & safety

| Artifact | Rule |
|----------|------|
| `.env` | Local Compose only; gitignored |
| `.env.example` | Committed template |
| `values-local.yaml` | Demo passwords OK for Kind only |
| `values-cloud.yaml` | Hosts only — **no** passwords |
| `voting-secrets` | Created in-cluster from Terraform / secret manager |
| `values-secrets.yaml` | Gitignored if used for local overrides |

## Acceptance

1. Compose: up → smoke → green without manual YAML edits.
2. Kubernetes: **only** `helm upgrade` / Argo Helm source deploys the app.
3. Kind NodePorts: vote `:8080`, result `:8081`, grafana `:3000`.
4. Cloud profile points apps at managed Redis/Postgres; in-cluster data replicas are 0.
5. No production secrets in Git.
