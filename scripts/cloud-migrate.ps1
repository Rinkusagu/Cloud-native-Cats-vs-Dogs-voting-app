# Cloud migrate helper: Terraform AKS + managed Redis/Postgres, then Helm/GitOps steps
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$TfDir = Join-Path $Root "terraform\environments\cloud"

if (-not (Test-Path (Join-Path $TfDir "terraform.tfvars"))) {
  Copy-Item (Join-Path $TfDir "terraform.tfvars.example") (Join-Path $TfDir "terraform.tfvars")
  Write-Host "Created terraform.tfvars — edit values, then re-run."
  exit 1
}

Push-Location $TfDir
try {
  terraform init
  terraform plan -out=tfplan
  Write-Host "Review plan. Continue apply? (y/N)"
  $ans = Read-Host
  if ($ans -ne "y" -and $ans -ne "Y") {
    Write-Host "Aborted."
    exit 0
  }
  terraform apply tfplan

  $redis = terraform output -raw redis_hostname
  $pg = terraform output -raw postgres_fqdn
  $kube = terraform output -raw kube_config_command

  Write-Host @"

== Cloud migrate checklist (Helm) ==
1. $kube
2. Patch helm/voting-app/values-cloud.yaml:
     config.redisHost / externalServices.redisHostname: $redis
     config.postgresHost / externalServices.postgresHostname: $pg
3. Create cluster secret (do NOT commit):
     kubectl -n voting-app create secret generic voting-secrets \
       --from-literal=POSTGRES_PASSWORD="`$(terraform output -raw postgres_password)" \
       --from-literal=REDIS_PASSWORD="`$(terraform output -raw redis_primary_key)" \
       --from-literal=GRAFANA_ADMIN_PASSWORD='<set-me>'
4. Deploy with Helm or Argo CD:
     helm upgrade --install voting-app ./helm/voting-app -n voting-app --create-namespace -f ./helm/voting-app/values-cloud.yaml
     # or: kubectl apply -f argocd/application-cloud.yaml
5. In-cluster redis/db replicas are 0 in values-cloud.yaml.

"@
}
finally {
  Pop-Location
}
