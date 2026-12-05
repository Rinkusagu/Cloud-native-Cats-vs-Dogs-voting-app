# Argo CD (GitOps) + Helm

Applications sync the Helm chart at `helm/voting-app` with environment value files.

## Kind / local

```bash
kubectl create namespace argocd
kubectl apply -n argocd -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d
```

Edit `application.yaml` `repoURL`, then:

```bash
kubectl apply -f argocd/application.yaml
```

Uses `values-local.yaml` (Kind images + demo secrets).

## Cloud migrate

1. Apply Terraform (`terraform/environments/cloud`).
2. Patch `helm/voting-app/values-cloud.yaml` managed Redis/Postgres hosts.
3. Create `voting-secrets` in the cluster (not committed).
4. Apply `argocd/application-cloud.yaml` (Helm + `values-cloud.yaml`).

## Manual Helm (without Argo CD)

```bash
# Local
helm upgrade --install voting-app ./helm/voting-app \
  -n voting-app --create-namespace \
  -f helm/voting-app/values-local.yaml

# Cloud
helm upgrade --install voting-app ./helm/voting-app \
  -n voting-app --create-namespace \
  -f helm/voting-app/values-cloud.yaml
```
