# Partie 4 : supervision

Chaîne utilisée : Node Exporter → Prometheus → PromQL → Grafana.

Fichiers concernés (dans `ansible/`) :

| Fichier | Rôle |
|---|---|
| `playbooks/node_exporter.yml` | Node Exporter sur web01 et db01 |
| `playbooks/monitoring.yml` | Prometheus et Grafana sur ops01 |
| `templates/prometheus.yml` | Configuration Prometheus (cibles, intervalle, règles) |
| `files/alerts.yml` | Règles d'alerte |
| `files/grafana-datasource.yml` | Source de données Prometheus dans Grafana |
| `files/grafana-dashboard-provider.yml` | Déclare le dossier des tableaux de bord |
| `files/grafana-dashboard-stockflow.json` | Tableau de bord « StockFlow - Infrastructure » |

## 1. Fonctionnement de la collecte

- Node Exporter tourne sur web01 et db01. Il lit l'état du système (`/proc`, `/sys`) et l'expose en texte sur `http://<serveur>:9100/metrics`.
- Prometheus, sur ops01, va chercher ces pages lui-même (modèle « pull ») toutes les **15 s** (`scrape_interval`). Les serveurs n'envoient rien.
- Les cibles `web01:9100` et `db01:9100` sont générées depuis l'inventaire Ansible (groupes `web` et `database`). Les noms sont résolus par le DNS du réseau Docker.
- À chaque collecte, Prometheus enregistre chaque valeur avec son horodatage et ajoute la série `up` : 1 si la collecte a réussi, 0 sinon.
- Les règles d'alerte sont évaluées toutes les 15 s (`evaluation_interval`).
- Grafana interroge Prometheus en PromQL via la source de données déclarée par Ansible.

**Pourquoi 15 s :** c'est assez fin pour voir un pic de quelques dizaines de secondes, et le volume de données reste faible avec 2 serveurs. Avec 15 s, un `rate(...[5m])` s'appuie sur une vingtaine de points.

**Vérifier :**
- http://localhost:9090/classic/targets : les deux cibles doivent être UP (capture 06).
- `docker exec ops01 bash -c 'echo > /dev/tcp/web01/9100 && echo ok'` : le port est joignable depuis ops01.
- `curl -s localhost:9090/api/v1/targets` : la même information en JSON.

## 2. Requêtes PromQL

Valeurs relevées le 24/12/2026 à 13:17, sur les deux serveurs.

### CPU utilisé

```promql
100 - (avg by(instance) (rate(node_cpu_seconds_total{mode="idle"}[5m])) * 100)
```

- **Métrique :** `node_cpu_seconds_total`, un compteur du temps passé par chaque cœur dans chaque mode (`idle`, `user`, `system`…).
- **Calcul :** `rate(...[5m])` donne la part de temps idle par seconde sur 5 minutes, pour chaque cœur. `avg by(instance)` fait la moyenne des cœurs d'un serveur. 100 moins ce pourcentage donne le CPU occupé.
- **Résultat :** 0,44 % sur web01 et db01. Pendant l'installation des paquets par Ansible, la courbe est montée à environ 90 % puis redescendue (capture 08).
- **Intérêt :** repérer une surcharge ou un processus qui tourne en boucle. Comme c'est une moyenne sur 5 minutes, un pic très court est lissé.

### Mémoire utilisée

```promql
100 * (1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes)
```

- **Métriques :** `MemTotal` (mémoire totale) et `MemAvailable` (mémoire encore utilisable sans swap, cache récupérable compris), deux jauges en octets.
- **Résultat :** 15,5 % sur db01 et 15,4 % sur web01, sur 7,65 Go (capture 09).
- **Intérêt :** `MemAvailable` est plus juste que `MemFree`, car Linux remplit la mémoire libre avec du cache. Une valeur qui monte durablement indique une fuite ou un manque de mémoire, avant que le système commence à tuer des processus.

### Espace disque disponible

```promql
100 * (node_filesystem_avail_bytes{mountpoint="/"} / node_filesystem_size_bytes{mountpoint="/"})
```

- **Métriques :** `node_filesystem_avail_bytes`, l'espace utilisable par un utilisateur normal, et `node_filesystem_size_bytes`, la taille totale, filtrés sur la racine `/`.
- **Résultat :** 92,4 % libre sur les deux serveurs, sur 452 Go (capture 10).
- **Intérêt :** un disque plein bloque PostgreSQL, les journaux et les sauvegardes. On surveille ce qui reste, pour réagir avant la saturation.
- **Correction nécessaire :** dans un conteneur, `/` est un système `overlay`, que Node Exporter ignore par défaut. Au départ, la requête ne renvoyait rien. `node_exporter.yml` retire `overlay` de la liste d'exclusion (`--collector.filesystem.fs-types-exclude`).

### Disponibilité

```promql
up
```

- **Métrique :** `up`, créée par Prometheus lui-même et non par Node Exporter : 1 si la dernière collecte a réussi, 0 sinon.
- **Résultat :** 1 pour web01 et pour db01 (capture 11). Avant l'installation de Node Exporter sur db01, la valeur était 0 et l'alerte `InstanceDown` s'est déclenchée (captures 02 et 03).
- **Intérêt :** c'est la première chose à regarder. Si `up` vaut 0, toutes les autres métriques de ce serveur sont absentes.

### Limite des mesures dans des conteneurs

Les conteneurs partagent le noyau de la machine virtuelle de Docker Desktop. Le CPU (10 cœurs), la mémoire (7,65 Go) et le disque (452 Go) remontés sont donc ceux de cette machine virtuelle, d'où des valeurs presque identiques pour web01 et db01. Sur de vrais serveurs, chacun aurait ses propres valeurs. `up` reste propre à chaque serveur.

## 3. Alertes (`ansible/files/alerts.yml`)

| Alerte | Condition | Durée | Gravité | Action de l'administrateur |
|---|---|---|---|---|
| `InstanceDown` | `up == 0` | 1 min | critical | Vérifier que le conteneur tourne (`docker ps`), puis Node Exporter (`service prometheus-node-exporter status`). Relancer `site.yml` si besoin. |
| `HighMemoryUsage` | mémoire utilisée > 90 % | 5 min | warning | Trouver le processus en cause (`top`, `ps aux --sort=-%mem`), le redémarrer ou augmenter la mémoire. |
| `LowDiskSpace` | espace libre sur `/` < 10 % | 5 min | warning | Purger les journaux et les anciennes sauvegardes, vérifier la rétention, agrandir le disque. |

- La durée (`for`) évite d'alerter sur un pic passager : la condition doit rester vraie pendant tout le délai.
- `InstanceDown` a une durée plus courte, parce qu'un serveur muet est plus grave et que l'erreur ne se corrige pas seule.
- Les fichiers sont vérifiés par `promtool check rules` et `promtool check config` avant d'être installés.
- Les alertes se consultent sur http://localhost:9090/classic/alerts. Il n'y a pas d'Alertmanager, donc aucune notification n'est envoyée : c'est une limite.

**Test réalisé :** `InstanceDown` est passée en FIRING pour db01 tant que Node Exporter n'y était pas installé (capture 03), puis est redevenue inactive (capture 07).

## 4. Tableau de bord Grafana

« StockFlow - Infrastructure », dans le dossier StockFlow : http://localhost:3000/d/stockflow-infra (capture 05).

| Panneau | Visualisation | Pourquoi |
|---|---|---|
| CPU utilisé (%) | graphique temporel | Le CPU varie vite : la courbe montre les pics et leur durée |
| Mémoire utilisée (%) | graphique temporel, zone rouge au-dessus de 90 % | On voit la tendance et le seuil de l'alerte |
| Espace disque disponible (%) | jauge (rouge < 10 %, orange < 20 %) | Valeur qui évolue lentement : la dernière valeur suffit |
| Disponibilité | indicateur d'état UP / DOWN | Lecture immédiate, en vert ou en rouge |

- Le tableau de bord est fourni à Grafana par Ansible (provisioning). Il est recréé à l'identique après une reconstruction, sans aucun clic.
- Il se rafraîchit toutes les 30 s et affiche la dernière heure par défaut.
- Il est protégé contre la suppression depuis l'interface (`disableDeletion`). Pour le modifier durablement, il faut changer le JSON puis relancer `monitoring.yml`.

## 5. Problèmes rencontrés

| Problème | Cause | Correction |
|---|---|---|
| Service `grafana-server` introuvable | Grafana 13 ne fournit qu'une unité systemd, et les conteneurs n'ont pas systemd | Script `/etc/init.d/grafana-server` déployé par Ansible (`templates/grafana-server.init`) |
| Interface Prometheus vide | Le paquet Debian n'inclut pas la nouvelle interface web | Utiliser l'ancienne interface, sous `/classic/` |
| Requête disque sans résultat | Racine `overlay` exclue par Node Exporter | Option `fs-types-exclude` sans `overlay` |
| `restart` de Node Exporter ou Prometheus sans effet, port 9100 déjà pris | Le script init.d retrouve le processus via `/proc/<pid>/exe`, illisible sans la capacité `SYS_PTRACE` que Docker retire | `capabilities { add = ["CAP_SYS_PTRACE"] }` sur les conteneurs dans Terraform |

Remarque : l'interface de Prometheus affiche l'heure en UTC (12:15), Grafana l'heure locale (13:15).

## Captures (`captures/`)

| N° | Contenu |
|---|---|
| 02 | Cibles : web01 UP, db01 DOWN (avant Node Exporter sur db01) |
| 03 | Alerte `InstanceDown` déclenchée pour db01 |
| 04 | Source de données Prometheus dans Grafana, test réussi |
| 05 | Tableau de bord Grafana, 4 panneaux |
| 06 | Cibles : les deux serveurs UP |
| 07 | Alertes inactives |
| 08 | Requête CPU (graphique sur 30 min) |
| 09 | Requête mémoire |
| 10 | Requête disque |
| 11 | Requête `up` |
