terraform {
  required_version = ">= 1.5.0"
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 3.110"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # Uncomment for remote state after bootstrap:
  # backend "azurerm" {}
}

provider "azurerm" {
  features {}
}

variable "resource_group" {
  type    = string
  default = "voting-app-rg"
}

variable "location" {
  type    = string
  default = "eastus"
}

variable "cluster_name" {
  type    = string
  default = "voting-app-aks"
}

# AKS managed control plane (1) + this many worker nodes (default 2)
variable "node_count" {
  type    = number
  default = 2
}

variable "postgres_admin_login" {
  type    = string
  default = "pgadmin"
}

variable "tags" {
  type = map(string)
  default = {
    project = "voting-app"
    stack   = "cloud-native"
  }
}

resource "random_password" "postgres" {
  length           = 24
  special          = true
  override_special = "!#-_"
}

resource "random_password" "redis" {
  length  = 24
  special = false
}

resource "azurerm_resource_group" "this" {
  name     = var.resource_group
  location = var.location
  tags     = var.tags
}

resource "azurerm_kubernetes_cluster" "this" {
  name                = var.cluster_name
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  dns_prefix          = "${var.cluster_name}-dns"

  default_node_pool {
    name       = "default"
    node_count = var.node_count
    vm_size    = "Standard_B2s"
  }

  identity {
    type = "SystemAssigned"
  }

  oidc_issuer_enabled       = true
  workload_identity_enabled = true

  tags = var.tags
}

resource "azurerm_redis_cache" "this" {
  name                = "${var.cluster_name}-redis"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  capacity            = 0
  family              = "C"
  sku_name            = "Basic"
  enable_non_ssl_port = false
  minimum_tls_version = "1.2"
  tags                = var.tags
}

resource "azurerm_postgresql_flexible_server" "this" {
  name                   = "${var.cluster_name}-pg"
  resource_group_name    = azurerm_resource_group.this.name
  location               = azurerm_resource_group.this.location
  version                = "16"
  administrator_login    = var.postgres_admin_login
  administrator_password = random_password.postgres.result
  sku_name               = "B_Standard_B1ms"
  storage_mb             = 32768
  zone                   = "1"

  authentication {
    password_auth_enabled = true
  }

  tags = var.tags
}

resource "azurerm_postgresql_flexible_server_database" "votes" {
  name      = "votes"
  server_id = azurerm_postgresql_flexible_server.this.id
  charset   = "UTF8"
  collation = "en_US.utf8"
}

output "aks_name" {
  value = azurerm_kubernetes_cluster.this.name
}

output "aks_fqdn" {
  value = azurerm_kubernetes_cluster.this.fqdn
}

output "redis_hostname" {
  value = azurerm_redis_cache.this.hostname
}

output "redis_ssl_port" {
  value = azurerm_redis_cache.this.ssl_port
}

output "postgres_fqdn" {
  value = azurerm_postgresql_flexible_server.this.fqdn
}

output "postgres_admin" {
  value = var.postgres_admin_login
}

output "kube_config_command" {
  value = "az aks get-credentials --resource-group ${azurerm_resource_group.this.name} --name ${azurerm_kubernetes_cluster.this.name}"
}

output "migrate_hint" {
  value = "Patch helm/voting-app/values-cloud.yaml hosts, create voting-secrets from TF outputs (never commit), then helm upgrade -f values-cloud.yaml or ArgoCD application-cloud.yaml."
}

# Sensitive values — terraform output -raw ...
output "postgres_password" {
  value     = random_password.postgres.result
  sensitive = true
}

output "redis_primary_key" {
  value     = azurerm_redis_cache.this.primary_access_key
  sensitive = true
}
