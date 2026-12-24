# StockFlow - projet final Infra

Automatisation de 3 serveurs Debian 13 (conteneurs Docker) : Terraform, Ansible, sauvegardes, supervision.

## Avancement

| Partie | Qui | État |
|---|---|---|
| 1. Terraform (conteneurs, réseau, volumes) | A | fait |
| 2. Ansible web01 | A | fait |
| 2. Ansible ops01 : Prometheus, Grafana | A | fait |
| 2. Ansible db01 + outils de sauvegarde | B | à faire |
| 3. Sauvegardes et restauration | B | à faire |
| 4. Supervision : PromQL, dashboard, alertes | A | fait (voir `supervision/`) |
| 5. Documentation | B / A | à faire |

## Serveurs

| Serveur | Rôle | Ports (Mac) |
|---|---|---|
| web01 | Nginx, page StockFlow, Node Exporter | SSH 2221, HTTP 8080 |
| db01 | PostgreSQL, Node Exporter | SSH 2222, PG 5433 |
| ops01 | Prometheus, Grafana, sauvegardes | SSH 2223, Grafana 3000, Prometheus 9090 |

## Arborescence

```
terraform-docker/   image Debian + Terraform
ansible/            inventaire, playbooks, fichiers, templates
supervision/        partie 4 : collecte, PromQL, alertes, dashboard
captures/           captures d'écran (preuves)
```

## Lancer

```bash
# image + infra
cd terraform-docker
cp ~/.ssh/stockflow.pub authorized_keys
docker build -t stockflow-debian13:latest .
cp terraform.tfvars.example terraform.tfvars   # mettre le mot de passe
terraform init && terraform apply

# configuration
cd ../ansible
ansible all -m ping
ansible-playbook playbooks/site.yml
```

## Accès

- Page : http://localhost:8080
- Prometheus : http://localhost:9090/classic/targets (pas de nouvelle interface dans le paquet Debian)
- Grafana : http://localhost:3000 (admin / admin au premier lancement), tableau de bord « StockFlow - Infrastructure »

## Écarts par rapport au sujet

- `data "docker_image"` au lieu de `resource` : le provider ne trouvait pas l'image locale (containerd).
- Volume `stockflow-backups` sur `/srv/backups` d'ops01.
- `monitoring.yml` séparé de `ops.yml` (supervision / sauvegardes).
- Script `/etc/init.d/grafana-server` : Grafana 13 n'a qu'un service systemd, absent des conteneurs.
- Capacité `SYS_PTRACE` sur les conteneurs : sinon `restart` des services init.d ne tue pas l'ancien processus.
- Passerelle du réseau déclarée (`network_gateway`) : évite que Terraform veuille recréer le réseau.
- `node_exporter.yml` : Node Exporter sur web01 et db01, avec la racine `overlay` prise en compte pour le disque.

## Limites connues

- Pas de systemd : après un redémarrage des conteneurs, seul SSH repart. Relancer `site.yml`.
- Mot de passe PostgreSQL en clair dans `group_vars/all.yml` (Vault prévu).
- Métriques CPU, mémoire et disque communes aux conteneurs (noyau de la VM Docker partagé).
- Pas d'Alertmanager : les alertes se lisent dans Prometheus, sans notification.
