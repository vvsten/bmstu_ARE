# Outputs from Terraform configuration

locals {
  kubeconfig_file = "${pathexpand("~/.kube")}/kind-config-${var.cluster_name}.yaml"
}

output "cluster_name" {
  description = "Name of the created KIND cluster"
  value       = var.cluster_name
}

output "kube_config_file" {
  description = "Path to the kubeconfig file"
  value       = local.kubeconfig_file
}

output "kube_config_env" {
  description = "KUBECONFIG environment variable to set"
  value       = "export KUBECONFIG=${local.kubeconfig_file}"
}

output "api_endpoint" {
  description = "Health check endpoint"
  value       = "http://localhost:${var.gateway_port}/health"
}

output "swagger_ui" {
  description = "Swagger UI endpoint"
  value       = "http://localhost:${var.gateway_port}/docs"
}

output "kubectl_command" {
  description = "kubectl command to access the cluster"
  value       = "export KUBECONFIG=${local.kubeconfig_file} && kubectl get nodes"
}
