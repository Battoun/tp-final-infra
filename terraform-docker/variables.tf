variable "image_name" {
  description = "Image Debian personnalisée"
  type        = string
  default     = "stockflow-debian13:latest"
}

variable "network_name" {
  description = "Nom du réseau Docker"
  type        = string
  default     = "stockflow-network"
}

variable "network_subnet" {
  description = "Sous-réseau Docker"
  type        = string
  default     = "172.20.0.0/16"
}

variable "network_gateway" {
  description = "Passerelle du réseau Docker (déclarée pour éviter une dérive du plan)"
  type        = string
  default     = "172.20.0.1"
}

variable "postgres_password" {
  description = "Mot de passe PostgreSQL"
  type        = string
  sensitive   = true
}
