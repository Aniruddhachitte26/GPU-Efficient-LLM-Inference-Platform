# The local platform (kind cluster, monitoring, autoscaling tools) as Terraform code.
# Same result as `make cluster-up monitoring-up autoscaling-up`, but Terraform remembers what it
# created, so one command can change it or remove it all.

locals {
  repo_root = abspath("${path.module}/../..")
}

resource "kind_cluster" "this" {
  name            = var.cluster_name
  node_image      = "kindest/node:v1.37.0"
  kubeconfig_path = pathexpand("~/.kube/config") # adds the context "kind-<name>" for kubectl
  wait_for_ready  = true

  kind_config {
    kind        = "Cluster"
    api_version = "kind.x-k8s.io/v1alpha4"

    node {
      role = "control-plane"

      # Same mount as kind/kind-config.yaml: pods read the model from the node's /models.
      extra_mounts {
        host_path      = "${local.repo_root}/models"
        container_path = "/models"
        read_only      = true
      }
    }
  }

  lifecycle {
    precondition {
      condition     = length(fileset("${local.repo_root}/models", "*.gguf")) > 0
      error_message = "No model in models/. Run `make model` first."
    }
  }
}

# Helm connects with the credentials of the cluster above, so Terraform knows the cluster comes first.
provider "helm" {
  kubernetes = {
    host                   = kind_cluster.this.endpoint
    client_certificate     = kind_cluster.this.client_certificate
    client_key             = kind_cluster.this.client_key
    cluster_ca_certificate = kind_cluster.this.cluster_ca_certificate
  }
}

# Release names, namespaces and versions match scripts/setup-monitoring.sh.
resource "helm_release" "monitoring" {
  name             = "kps"
  repository       = "https://prometheus-community.github.io/helm-charts"
  chart            = "kube-prometheus-stack"
  version          = trimspace(file("${local.repo_root}/monitoring/CHART_VERSION"))
  namespace        = "monitoring"
  create_namespace = true
  timeout          = 900 # the first run downloads large images
  values           = [file("${local.repo_root}/monitoring/kube-prometheus-stack-values.yaml")]
}

# Keep both versions in sync with scripts/setup-autoscaling.sh.
resource "helm_release" "metrics_server" {
  name       = "metrics-server"
  repository = "https://kubernetes-sigs.github.io/metrics-server/"
  chart      = "metrics-server"
  version    = "3.14.0"
  namespace  = "kube-system"

  # kind's kubelets use self-signed certificates, which metrics-server rejects by default.
  set_list = [{
    name  = "args"
    value = ["--kubelet-insecure-tls"]
  }]
}

resource "helm_release" "keda" {
  name             = "keda"
  repository       = "https://kedacore.github.io/charts"
  chart            = "keda"
  version          = "2.21.2"
  namespace        = "keda"
  create_namespace = true
}
