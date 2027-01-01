# StockFlow - Guide de déploiement et d'exploitation

Automatisation de 3 serveurs Debian 13 (conteneurs Docker) : provisionnement, configuration, sauvegardes et supervision.

Binôme : Baptiste Canva et Enzo Leprince

## 1. Architecture

| Serveur | Rôle | Composants | Ports sur le poste |
|---|---|---|---|
| web01 | Web | Nginx, page StockFlow, Node Exporter | SSH 2221, HTTP 8080 |
| db01 | Données | PostgreSQL 17, Node Exporter | SSH 2222, PostgreSQL 5433 |
| ops01 | Exploitation | Prometheus, Grafana, sauvegardes, cron | SSH 2223, Grafana 3000, Prometheus 9090 |

Les trois conteneurs sont sur le réseau `stockflow-network` (172.20.0.0/16) et se joignent par leur nom.

| Volume | Monté sur | Contenu |
|---|---|---|
| `stockflow-postgres-data` | db01 `/var/lib/postgresql` | données |
| `stockflow-postgres-config` | db01 `/etc/postgresql` | configuration |
| `stockflow-backups` | ops01 `/srv/backups` | sauvegardes |

## 2. Prérequis

- Docker Desktop démarré (avec Docker Compose)
- Terraform 1.5 ou plus (ou OpenTofu)
- Ansible et Python 3 (`brew install ansible`)
- Collection : `ansible-galaxy collection install -r ansible/requirements.yml`
- Accès à Internet (paquets Debian et dépôt Grafana)

## 3. Organisation des fichiers

```
terraform-docker/   Dockerfile, compose.yaml (build de l'image), fichiers .tf
ansible/            inventaire, variables, playbooks, fichiers, templates
tests/              test de restauration automatisé
supervision/        détail de la partie supervision
captures/rendu/     preuves (captures et sorties texte)
```

## 4. Déploiement

```bash
# 1. Clé SSH utilisée par Ansible (une seule fois)
ssh-keygen -t ed25519 -N '' -f ~/.ssh/stockflow

# 2. Image Debian personnalisée (SSH, Python, sudo, utilisateur "ansible")
cd terraform-docker
cp ~/.ssh/stockflow.pub authorized_keys
docker compose build

# 3. Infrastructure
cp terraform.tfvars.example terraform.tfvars   # renseigner un mot de passe
terraform init
terraform plan      # vérifier avant d'appliquer
terraform apply

# 4. Configuration des 3 serveurs
cd ../ansible
ansible all -m ping
ansible-playbook playbooks/site.yml
```

Suppression : `cd terraform-docker && terraform destroy`.
**Attention : cela supprime aussi les trois volumes, donc les données et les sauvegardes.**

SSH et inventaire : Ansible se connecte à `127.0.0.1` sur les ports 2221 à 2223, avec l'utilisateur `ansible` et la clé `~/.ssh/stockflow` (voir `ansible/inventory.ini`).

Mot de passe PostgreSQL : généré au premier lancement dans `~/.stockflow/pg_password` sur le poste de pilotage. Il n'est pas dans Git.

## 5. Accès aux services

| Service | Adresse |
|---|---|
| Page StockFlow | http://localhost:8080 |
| Prometheus | http://localhost:9090/classic/targets |
| Grafana | http://localhost:3000 (identifiants d'usine au premier accès, à changer) |
| PostgreSQL | `docker exec -it -u postgres db01 psql -d stockflow` |

## 6. Vérifications

| Quoi | Commande |
|---|---|
| Conteneurs | `docker ps` |
| Dérive Terraform | `terraform plan` doit afficher `No changes` |
| Idempotence | relancer `site.yml` : `changed=0` |
| Page web | `curl http://localhost:8080` |
| Cibles supervisées | page Prometheus `Status > Targets` |
| Sauvegardes | `docker exec ops01 tail /var/log/stockflow-backup.log` |

### Infrastructure (Terraform)
![Terraform](captures/rendu/01_terraform.png)

### Communication entre serveurs
![Réseau](captures/rendu/02_reseau.png)

### Configuration Ansible et idempotence
![Ansible](captures/rendu/03_ansible.png)

### Page web
![Page StockFlow](captures/rendu/09_page_web.png)

### Base de données
![Base](captures/rendu/04_base.png)

## 7. Sauvegarde

Script : `/opt/stockflow/backup.sh` sur ops01 (source : `ansible/templates/backup.sh.j2`).

- **Fréquence et moment :** tous les jours à 2 h UTC (cron de l'utilisateur `ansible`), la nuit, quand l'activité est faible.
- **Conservation :** 7 jours. La purge n'a lieu qu'après une sauvegarde réussie.
- **Format :** `pg_dump -F c`, fichier `stockflow_AAAAMMJJ_HHMMSS.dump`, contrôlé par `pg_restore --list`.
- **Journal :** `/var/log/stockflow-backup.log`.
- **Erreurs :** code retour 1, message au journal, fichier incomplet supprimé. Un verrou empêche deux sauvegardes simultanées.
- **Mot de passe :** dans `/etc/stockflow/pgpass` (droits 0600), pas dans le script.

Lancement manuel : `docker exec -u ansible ops01 /opt/stockflow/backup.sh`

![Sauvegarde et cron](captures/rendu/05_sauvegarde.png)
![Rétention et gestion d'erreur](captures/rendu/07_retention_erreur.png)

## 8. Restauration

```bash
# 1. Choisir une sauvegarde
docker exec ops01 ls -lt /srv/backups/stockflow
# 2. Restaurer (remplace le contenu actuel de la base)
docker exec -u ansible ops01 /opt/stockflow/restore.sh /srv/backups/stockflow/<fichier>.dump
# 3. Vérifier
docker exec -u postgres db01 psql -d stockflow -c 'select * from products'
```

La restauration se fait en une seule transaction : en cas d'erreur, la base reste inchangée.

Si db01 est perdu : `terraform apply -replace=docker_container.db01`, puis `ansible-playbook playbooks/site.yml`. Les volumes conservent données et configuration. Si les volumes sont aussi perdus, les mêmes commandes recréent la base de test, puis il faut restaurer un dump.

### Test réalisé (`./tests/restauration.sh`)
![Test de restauration](captures/rendu/06_restauration.png)

### Recréation de db01 sans perte
![Recréation de db01](captures/rendu/08_recreation_db01.png)

Les heures des journaux des conteneurs sont en UTC, soit une heure de moins que l'heure française en hiver.

### Objectifs de reprise

| Objectif | Valeur | Justification |
|---|---|---|
| RPO | 24 h | Une sauvegarde par jour : on peut perdre au plus les données saisies depuis 2 h UTC la veille. Pour faire mieux : sauvegarder plus souvent ou archiver les WAL. |
| RTO | 1 h | La restauration du jeu de test prend moins d'une seconde et la reconstruction complète quelques minutes. La marge couvre le diagnostic, le choix du dump et une base plus volumineuse. À retester quand la base grossit. |

## 9. Supervision

Node Exporter (web01, db01) → Prometheus (collecte toutes les 15 s) → Grafana. Les requêtes PromQL commentées et les alertes sont détaillées dans [supervision/README.md](supervision/README.md).

| Alerte | Condition | Durée | Gravité |
|---|---|---|---|
| InstanceDown | `up == 0` | 1 min | critical |
| HighMemoryUsage | mémoire > 90 % | 5 min | warning |
| LowDiskSpace | disque libre < 10 % | 5 min | warning |

### Tableau de bord
![Grafana](captures/rendu/12_grafana_dashboard.png)

### Cibles et règles
![Cibles](captures/rendu/10_cibles_up.png)
![Règles](captures/rendu/11_regles_alerte.png)

### Alerte provoquée (Node Exporter arrêté sur db01)
![Cible DOWN](captures/rendu/13_cible_down.png)
![Alerte déclenchée](captures/rendu/14_alerte_firing.png)

### Requêtes PromQL
![CPU](captures/rendu/15_promql_cpu.png)
![Mémoire](captures/rendu/16_promql_memoire.png)
![Disque](captures/rendu/17_promql_disque.png)
![Disponibilité](captures/rendu/18_promql_up.png)

## 10. Choix et écarts par rapport au sujet

- `data "docker_image"` au lieu de `resource` : le provider ne trouvait pas l'image locale.
- Docker Compose construit l'image ; Terraform reste seul à créer les conteneurs.
- `CAP_SYS_PTRACE` : sans systemd, `restart` des services en a besoin. Le préfixe `CAP_` évite que Terraform recrée les conteneurs à chaque `apply`.
- Volumes pour la configuration PostgreSQL et les sauvegardes.
- Tables créées au nom de `stockflow_app`, sinon `pg_dump` échoue.
- `warehouses.name` unique et initialisation exécutée une seule fois : pas de doublons.
- `pg_hba.conf` limité à la base et à l'utilisateur de l'application.
- `monitoring.yml` (supervision) séparé de `ops.yml` (sauvegardes).

## 11. Limites

- Les sauvegardes sont sur la même machine que la base : une copie externe (et chiffrée) serait nécessaire en production.
- `terraform destroy` efface données et sauvegardes.
- Pas de systemd : après un redémarrage des conteneurs, seul SSH repart. Relancer `site.yml`.
- Si le Mac dort à 2 h, la sauvegarde planifiée n'est pas garantie.
- Pas d'Alertmanager : aucune notification.
- Métriques CPU, mémoire et disque communes aux conteneurs (même machine virtuelle Docker).
- Ports publiés sur toutes les interfaces du poste et identifiants Grafana d'usine : à restreindre hors TP.
- Un ancien mot de passe PostgreSQL reste dans l'historique Git : ne jamais le réutiliser.
