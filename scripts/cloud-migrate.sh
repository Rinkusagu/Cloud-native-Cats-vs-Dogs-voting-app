#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TF_DIR="$ROOT/terraform/environments/cloud"

if [[ ! -f "$TF_DIR/terraform.tfvars" ]]; then
  cp "$TF_DIR/terraform.tfvars.example" "$TF_DIR/terraform.tfvars"
  echo "Created terraform.tfvars — edit values, then re-run."
  exit 1
fi

cd "$TF_DIR"
terraform init
terraform plan -out=tfplan
read -r -p "Review plan. Continue apply? (y/N) " ans
[[ "$ans" == "y" || "$ans" == "Y" ]] || { echo "Aborted."; exit 0; }
terraform apply tfplan

REDIS="$(terraform output -raw redis_hostname)"
PG="$(terraform output -raw postgres_fqdn)"
KUBE="$(terraform output -raw kube_config_command)"

cat <<EOF

== Cloud migrate checklist (Helm) ==
1. $KUBE
2. Patch helm/voting-app/values-cloud.yaml:
     config.redisHost / externalServices.redisHostname: $REDIS
     config.postgresHost / externalServices.postgresHostname: $PG
3. Create cluster secret (do NOT commit):
     kubectl -n voting-app create secret generic voting-secrets \\
       --from-literal=POSTGRES_PASSWORD="\$(terraform output -raw postgres_password)" \\
       --from-literal=REDIS_PASSWORD="\$(terraform output -raw redis_primary_key)" \\
       --from-literal=GRAFANA_ADMIN_PASSWORD='<set-me>'
4. Deploy with Helm or Argo CD:
     helm upgrade --install voting-app ./helm/voting-app -n voting-app --create-namespace -f ./helm/voting-app/values-cloud.yaml
     # or: kubectl apply -f argocd/application-cloud.yaml
5. In-cluster redis/db replicas are 0 in values-cloud.yaml.

EOF
