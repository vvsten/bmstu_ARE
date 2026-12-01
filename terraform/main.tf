# Terraform configuration for managing KIND Kubernetes cluster
# Uses null_resource + kind CLI (no official kind provider exists)

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    null = {
      source  = "hashicorp/null"
      version = ">= 3.2.0"
    }
  }
}

# ── KIND Cluster creation ─────────────────────────────────────────
resource "null_resource" "kind_cluster" {
  triggers = {
    cluster_name  = var.cluster_name
    node_image    = "${var.image_registry}/${var.node_image}:${var.node_image_version}"
    gateway_port  = var.gateway_port
    kubeconfig_md5 = md5("kubeconfig-${var.cluster_name}")
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    command     = <<-EOT
      set -e
      if kind get clusters 2>/dev/null | grep -q "^${var.cluster_name}$"; then
        kind delete cluster --name ${var.cluster_name} 2>/dev/null || true
      fi
      cat > /tmp/kind-config-${var.cluster_name}.yaml <<KIND_EOF
      kind: Cluster
      apiVersion: kind.x-k8s.io/v1alpha4
      nodes:
        - role: control-plane
          image: ${var.image_registry}/${var.node_image}:${var.node_image_version}
          extraPortMappings:
            - containerPort: ${var.gateway_port}
              hostPort: ${var.gateway_port}
              protocol: TCP
      KIND_EOF
      kind create cluster --name ${var.cluster_name} --config /tmp/kind-config-${var.cluster_name}.yaml --wait ${var.kind_wait_timeout}
      kind get kubeconfig --name ${var.cluster_name} > ${pathexpand("~/.kube")}/kind-config-${var.cluster_name}.yaml
    EOT
  }

  provisioner "local-exec" {
    when    = destroy
    command = "kind delete cluster --name ${self.triggers["cluster_name"]} 2>/dev/null || true"
  }
}

# ── Gateway API CRDs installation ─────────────────────────────────
resource "null_resource" "install_gateway_api_crd" {
  depends_on = [null_resource.kind_cluster]

  triggers = {
    cluster_name = var.cluster_name
  }

  provisioner "local-exec" {
    command = <<EOT
      sleep 15
      export KUBECONFIG=${pathexpand("~/.kube")}/kind-config-${var.cluster_name}.yaml
      kubectl wait --for=condition=Ready nodes --all --timeout=${var.kind_wait_timeout} 2>/dev/null || true
      kubectl apply -f https://raw.githubusercontent.com/kubernetes-sigs/gateway-api/main/config/crd/standard/gateway.networking.k8s.io_gatewayclasses.yaml
      kubectl apply -f https://raw.githubusercontent.com/kubernetes-sigs/gateway-api/main/config/crd/standard/gateway.networking.k8s.io_gateways.yaml
      kubectl apply -f https://raw.githubusercontent.com/kubernetes-sigs/gateway-api/main/config/crd/standard/gateway.networking.k8s.io_httproutes.yaml
    EOT
  }
}
