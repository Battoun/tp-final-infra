#!/bin/bash
# Test de restauration : insérer, sauvegarder, casser, restaurer, vérifier
set -Eeuo pipefail
OUT="$(dirname "$0")/../captures/rendu/06_restauration.txt"

sql() { docker exec -u postgres db01 psql -d stockflow -v ON_ERROR_STOP=1 -c "$1"; }
ops() { docker exec -u ansible ops01 "$@"; }
etape() { echo; echo "=== [$(date '+%F %T')] $*"; }
ETAT="SELECT p.reference, p.name, s.quantity FROM products p LEFT JOIN stock s ON s.product_id = p.id ORDER BY p.reference"

{
  etape "1. Insertion de données de test"
  sql "INSERT INTO products (name, reference) VALUES ('Produit de test 1','TEST-001'), ('Produit de test 2','TEST-002') ON CONFLICT DO NOTHING"
  sql "$ETAT"
  AVANT=$(sql "$ETAT")

  etape "2. Sauvegarde"
  ops /opt/stockflow/backup.sh
  DUMP=$(ops bash -c 'ls -1t /srv/backups/stockflow/*.dump | head -1')
  ops ls -l "$DUMP"

  etape "3. Simulation d'une perte de données"
  sql "DELETE FROM products WHERE reference LIKE 'TEST-%'"
  sql "UPDATE stock SET quantity = 0"
  sql "$ETAT"

  etape "4. Restauration de $DUMP"
  DEBUT=$(date +%s)
  ops /opt/stockflow/restore.sh "$DUMP"
  echo "Durée de restauration : $(( $(date +%s) - DEBUT )) s"

  etape "5. Vérification"
  sql "$ETAT"
  if [ "$AVANT" = "$(sql "$ETAT")" ]; then echo "RÉSULTAT : données identiques, test réussi"; else echo "RÉSULTAT : ÉCHEC"; exit 1; fi
} 2>&1 | tee "$OUT"
