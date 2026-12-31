# L'image est construite au préalable avec "docker build" : Terraform la lit, il ne la télécharge pas
data "docker_image" "debian" {
  name = var.image_name
}

resource "docker_network" "stockflow" {
  name = var.network_name

  ipam_config {
    subnet  = var.network_subnet
    gateway = var.network_gateway
  }
}

resource "docker_volume" "postgres_data" {
  name = "stockflow-postgres-data"
}

# La configuration doit survivre avec les données : sans elle, un db01 recréé ne retrouve pas sa base
resource "docker_volume" "postgres_config" {
  name = "stockflow-postgres-config"
}

# Ajout : volume pour que les sauvegardes survivent à la suppression du conteneur ops01
resource "docker_volume" "backups" {
  name = "stockflow-backups"
}

resource "docker_container" "web01" {
  name  = "web01"
  image = data.docker_image.debian.id

  restart = "unless-stopped"

  # Sans systemd, les scripts init.d retrouvent leurs processus via /proc/<pid>/exe :
  # il faut SYS_PTRACE pour que root puisse le lire, sinon "restart" ne tue pas l'ancien processus
  capabilities {
    add = ["CAP_SYS_PTRACE"]
  }

  networks_advanced {
    name = docker_network.stockflow.name
  }

  ports {
    internal = 22
    external = 2221
  }

  ports {
    internal = 80
    external = 8080
  }
}

resource "docker_container" "db01" {
  name  = "db01"
  image = data.docker_image.debian.id

  restart = "unless-stopped"

  # Sans systemd, les scripts init.d retrouvent leurs processus via /proc/<pid>/exe :
  # il faut SYS_PTRACE pour que root puisse le lire, sinon "restart" ne tue pas l'ancien processus
  capabilities {
    add = ["CAP_SYS_PTRACE"]
  }

  networks_advanced {
    name = docker_network.stockflow.name
  }

  ports {
    internal = 22
    external = 2222
  }

  ports {
    internal = 5432
    external = 5433
  }

  volumes {
    volume_name    = docker_volume.postgres_data.name
    container_path = "/var/lib/postgresql"
  }

  volumes {
    volume_name    = docker_volume.postgres_config.name
    container_path = "/etc/postgresql"
  }

  env = [
    "POSTGRES_PASSWORD=${var.postgres_password}"
  ]
}

resource "docker_container" "ops01" {
  name  = "ops01"
  image = data.docker_image.debian.id

  restart = "unless-stopped"

  # Sans systemd, les scripts init.d retrouvent leurs processus via /proc/<pid>/exe :
  # il faut SYS_PTRACE pour que root puisse le lire, sinon "restart" ne tue pas l'ancien processus
  capabilities {
    add = ["CAP_SYS_PTRACE"]
  }

  networks_advanced {
    name = docker_network.stockflow.name
  }

  ports {
    internal = 22
    external = 2223
  }

  ports {
    internal = 3000
    external = 3000
  }

  ports {
    internal = 9090
    external = 9090
  }

  volumes {
    volume_name    = docker_volume.backups.name
    container_path = "/srv/backups"
  }
}
