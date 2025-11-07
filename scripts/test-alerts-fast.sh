#!/usr/bin/env bash
set -euo pipefail

NAMESPACE_MON="monitoring-8"
NAMESPACE_APP="la-huella-8"

echo "🚀 Iniciando simulación rápida de alertas..."
echo "------------------------------------------------------------"

# Limpieza previa
echo "🧹 Eliminando jobs y pods temporales antiguos..."
kubectl delete jobs,pods -n "$NAMESPACE_APP" -l "test-alert=true" --ignore-not-found
kubectl delete job -n "$NAMESPACE_MON" -l "test-alert=true" --ignore-not-found || true

# 1️⃣ Alta carga de CPU y memoria
echo "🔥 Forzando HighCPUUsage y HighMemoryUsage..."
kubectl run cpu-mem-stress \
  -n "$NAMESPACE_APP" \
  --image=busybox \
  --restart=Never \
  --labels="test-alert=true" \
  -- sh -c "echo 'Simulando carga CPU/memoria...'; while true; do dd if=/dev/zero of=/dev/null bs=10M count=100; sleep 0.5; done" &

PID=$!
echo "👉 Carga simulada (PID=$PID)"
sleep 15  # tiempo suficiente para que Prometheus recoja varias muestras

# 2️⃣ Simular un Pod Not Ready
echo "🚨 Simulando PodNotReady..."
kubectl run pod-not-ready \
  -n "$NAMESPACE_APP" \
  --image=busybox \
  --restart=Never \
  --labels="test-alert=true" \
  -- sh -c "sleep 300" > /dev/null 2>&1 &

# 3️⃣ Simular un certificado a punto de expirar
echo "🔒 Creando certificado con expiración en 1h..."
kubectl apply -n "$NAMESPACE_APP" -f - <<EOF
apiVersion: cert-manager.io/v1
kind: Certificate
metadata:
  name: cert-expiring-soon
  labels:
    test-alert: "true"
spec:
  secretName: cert-expiring-soon
  duration: 1h
  renewBefore: 30m
  dnsNames:
    - "test.la-huella-8.local"
  issuerRef:
    name: test-selfsigned
    kind: ClusterIssuer
EOF

# 4️⃣ Crear un Job fallido
echo "💥 Creando BackupJobFailed..."
kubectl apply -n "$NAMESPACE_APP" -f - <<EOF
apiVersion: batch/v1
kind: Job
metadata:
  name: fail-backup
  labels:
    app: backup
    test-alert: "true"
spec:
  template:
    spec:
      restartPolicy: Never
      containers:
        - name: fail
          image: busybox
          command: ["sh", "-c", "echo 'Provocando fallo intencional...'; exit 1"]
EOF

echo "⏳ Esperando 30 segundos para que Prometheus evalúe las reglas..."
sleep 30

echo
echo "✅ Alertas generadas. Verifica en:"
echo "   - Prometheus:   http://localhost:9090/alerts"
echo "   - Alertmanager: http://localhost:9093/#/alerts"
echo
echo "🧩 Para detener la carga CPU/memoria, ejecuta:"
echo "   kill $PID"
