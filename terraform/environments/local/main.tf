terraform {
  required_version = ">= 1.5.0"
  required_providers {
    null = {
      source  = "hashicorp/null"
      version = "~> 3.2"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}

variable "kind_cluster_name" {
  type    = string
  default = "voting-app"
}

variable "kind_config_path" {
  type    = string
  default = "../../../kind/cluster.yaml"
}

resource "null_resource" "kind_cluster" {
  triggers = {
    cluster_name = var.kind_cluster_name
    config_hash  = filesha256(var.kind_config_path)
  }

  provisioner "local-exec" {
    command = <<-EOT
      kind get clusters | grep -qx ${var.kind_cluster_name} || kind create cluster --config ${var.kind_config_path}
    EOT
  }

  provisioner "local-exec" {
    when    = destroy
    command = "kind delete cluster --name ${self.triggers.cluster_name}"
  }
}

output "cluster_name" {
  value = var.kind_cluster_name
}

output "next_steps" {
  value = "Run scripts/kind-up.ps1 (or .sh) to build images, load into Kind, and helm upgrade with values-local.yaml"
}
