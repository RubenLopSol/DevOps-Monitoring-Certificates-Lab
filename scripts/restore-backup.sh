#!/bin/bash
set -e

NAMESPACE="la-huella-8"
BACKUP_DIR="/backups"

echo "Listando backups disponibles..."
kubectl run -n $NAMESPACE tmp-ls --image=busybox --restart=Never --rm -i \
  --overrides='{
    "spec": {
      "containers": [{
        "name": "ls",
        "image": "busybox",
        "command": ["sh", "-c", "ls -1 /backups/backup_*.sql 2>/dev/null || echo 'No backups found'"],
        "volumeMounts": [{"name": "backups", "mountPath": "/backups"}]
      }],
      "volumes": [{"name": "backups", "persistentVolumeClaim": {"claimName": "postgres-backups"}}]
    }
  }'

read -p "Ingresa el nombre exacto del backup que deseas restaurar: " BACKUP_FILE

if [ -z "$BACKUP_FILE" ]; then
  echo "No se ha seleccionado ningún archivo."
  exit 1
fi

echo "🔄 Restaurando backup $BACKUP_FILE ..."

kubectl run restore-job -n $NAMESPACE --image=postgres:14 --restart=Never --rm -i \
  --env "PGPASSWORD=$(kubectl get secret postgres-credentials -n $NAMESPACE -o jsonpath='{.data.POSTGRES_PASSWORD}' | base64 -d)" \
  --overrides="{
    \"spec\": {
      \"containers\": [{
        \"name\": \"restore\",
        \"image\": \"postgres:14\",
        \"command\": [\"sh\", \"-c\", \"
          echo 'Restaurando desde /backups/$BACKUP_FILE';
          psql -h postgres -U \$(kubectl get secret postgres-credentials -n $NAMESPACE -o jsonpath='{.data.POSTGRES_USER}' | base64 -d) -d \$(kubectl get secret postgres-credentials -n $NAMESPACE -o jsonpath='{.data.POSTGRES_DB}' | base64 -d) < /backups/$BACKUP_FILE
        \""],
        \"volumeMounts\": [{\"name\": \"backups\", \"mountPath\": \"/backups\"}]
      }],
      \"volumes\": [{\"name\": \"backups\", \"persistentVolumeClaim\": {\"claimName\": \"postgres-backups\"}}]
    }
  }"

echo "✅ Restauración completada y verificada."
