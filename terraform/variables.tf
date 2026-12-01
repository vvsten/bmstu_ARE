# Variables for KIND cluster configuration

variable "cluster_name" {
  description = "Name of the KIND cluster"
  type        = string
  default     = "akub"
}

variable "node_image_version" {
  description = "Kubernetes version for the KIND node image"
  type        = string
  default     = "v1.29.2"
}

variable "image_registry" {
  description = "Registry for the KIND node image"
  type        = string
  default     = "docker.io"
}

variable "node_image" {
  description = "Base KIND node image name"
  type        = string
  default     = "kindest/node"
}

variable "gateway_port" {
  description = "Host port to map for Gateway API (HTTP)"
  type        = number
  default     = 8000
}

variable "kind_wait_timeout" {
  description = "Maximum time to wait for the cluster to be ready"
  type        = string
  default     = "300s"
}

variable "namespace" {
  description = "Kubernetes namespace for the application"
  type        = string
  default     = "audio-service"
}

variable "app_image_repository" {
  description = "Docker image repository for the audio transcriber"
  type        = string
  default     = "acme-audio-transcriber"
}

variable "app_image_tag" {
  description = "Docker image tag for the audio transcriber"
  type        = string
  default     = "latest"
}

variable "helm_release_name" {
  description = "Name of the Helm release"
  type        = string
  default     = "audio-transcriber"
}

variable "helm_chart_path" {
  description = "Path to the Helm chart directory"
  type        = string
  default     = "../helm-chart"
}

variable "deploy_app" {
  description = "Whether to deploy the application via Helm after cluster creation"
  type        = bool
  default     = true
}
