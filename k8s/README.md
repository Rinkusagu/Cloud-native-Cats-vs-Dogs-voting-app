# Legacy Kustomize (do not use for deploys)

**Kubernetes in this project uses Helm only:** [`../helm/voting-app`](../helm/voting-app).

| Path | Tool |
|------|------|
| Kind | `scripts/kind-up.*` → `helm upgrade -f values-local.yaml` |
| GitOps | `argocd/application*.yaml` → Helm chart |
| Cloud | `values-cloud.yaml` + Helm / Argo CD |

These `k8s/` overlays are reference-only. Change templates under `helm/voting-app/templates` and environment values under `values-*.yaml`.
