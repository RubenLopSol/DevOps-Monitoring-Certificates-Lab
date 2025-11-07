# DevOps Monitoring & Certificates Lab

Este proyecto combina dos ejercicios complementarios dentro del mismo entorno Kubernetes:

1. **Automatización de certificados TLS con Cert-Manager y NGINX Ingress**.  
2. **Implementación de un stack de monitorización y alertas con Prometheus, Alertmanager, Grafana y Loki**.

El objetivo es disponer de un entorno completo donde la **seguridad (HTTPS)** y la **observabilidad (métricas y alertas)** trabajen de forma integrada.

---

## 1. Cert-Manager y HTTPS Automatizado

### Descripción

Cert-Manager gestiona de forma automática los certificados TLS dentro del clúster, emitiéndolos, validándolos y renovándolos antes de su expiración.  
En este proyecto se configuró una **autoridad certificadora (CA) local** y se generaron certificados firmados automáticamente para los servicios internos.

---

### Archivos principales

| Archivo | Descripción |
|----------|-------------|
| `cert-manager.yaml` | Despliegue del operador Cert-Manager y CRDs. |
| `ca-issuer.yaml` | Define el *ClusterIssuer* raíz (CA local). |
| `certificate.yaml` | Genera el certificado TLS `app-tls` para la aplicación. |
| `ingress.yaml` | Configura HTTPS con NGINX Ingress y el certificado emitido. |

---

### Validaciones

```bash
kubectl get certificates -A
kubectl describe certificate app-tls -n la-huella-8
kubectl get secret app-tls -n la-huella-8
````

El Ingress expone el endpoint HTTPS automáticamente con el certificado emitido:

```http
https://app.la-huella-8.local

```

---

### Alertas de Certificados

Prometheus monitoriza el recurso `certmanager_certificate_expiration_timestamp_seconds`
para detectar certificados próximos a expirar (alerta: **CertificateExpiringSoon**).

---

## 2. Stack de Monitorización

### Componentes

| Componente             | Descripción                                                                                |
| ---------------------- | ------------------------------------------------------------------------------------------ |
| **Prometheus**         | Servidor de métricas central que recopila datos de cAdvisor, kubelet y kube-state-metrics. |
| **Alertmanager**       | Procesa y agrupa alertas provenientes de Prometheus.                                       |
| **Grafana**            | Panel de visualización para métricas y alertas.                                            |
| **Loki**               | Agregador de logs para análisis y correlación.                                             |
| **kube-state-metrics** | Expone métricas sobre el estado de los objetos de Kubernetes.                              |

---

### Archivos relevantes

| Archivo                           | Función                                                     |
| --------------------------------- | ----------------------------------------------------------- |
| `prometheus.yaml`                 | Despliegue de Prometheus (con recarga dinámica habilitada). |
| `prometheus-config-complete.yaml` | ConfigMap de scraping, alertas y targets.                   |
| `prometheus-alerts.yaml`          | Reglas de alertas personalizadas.                           |
| `alertmanager.yaml`               | Configuración y webhook receiver.                           |
| `grafana.yaml`                    | Dashboard y servicio de visualización.                      |
| `loki.yaml`                       | Agregador de logs.                                          |

---

## 3. Sistema de Alertas

Prometheus evalúa las métricas definidas en `prometheus-alerts.yaml` para generar alertas automáticas.

| Alerta                      | Descripción                           | Métrica                                                |
| --------------------------- | ------------------------------------- | ------------------------------------------------------ |
| **HighCPUUsage**            | Uso de CPU > 80% durante más de 5 min | `container_cpu_usage_seconds_total`                    |
| **HighMemoryUsage**         | Uso de memoria > 85%                  | `container_memory_usage_bytes`                         |
| **PodNotReady**             | Pod no en estado Running              | `kube_pod_status_ready`                                |
| **CertificateExpiringSoon** | Certificado TLS expira en < 30 días   | `certmanager_certificate_expiration_timestamp_seconds` |
| **BackupJobFailed**         | Job `postgres-backup` fallido         | `kube_job_failed`                                      |

---

### Script de simulación (`scripts/test-alerts.sh`)

Este script permite forzar manualmente las condiciones de las alertas para pruebas y grabaciones:

```bash
#!/usr/bin/env bash
set -euo pipefail

NAMESPACE_MON="monitoring-8"
NAMESPACE_APP="la-huella-8"

echo "Iniciando simulación rápida de alertas..."
echo "------------------------------------------------------------"

# Limpieza previa
echo "Eliminando jobs y pods temporales antiguos..."
kubectl delete jobs,pods -n "$NAMESPACE_APP" -l "test-alert=true" --ignore-not-found
kubectl delete job -n "$NAMESPACE_MON" -l "test-alert=true" --ignore-not-found || true

# Alta carga de CPU y memoria
echo "Forzando HighCPUUsage y HighMemoryUsage..."
kubectl run cpu-mem-stress \
  -n "$NAMESPACE_APP" \
  --image=busybox \
  --restart=Never \
  --labels="test-alert=true" \
  -- sh -c "echo 'Simulando carga CPU/memoria...'; while true; do dd if=/dev/zero of=/dev/null bs=10M count=100; sleep 0.5; done" &

PID=$!
echo "Carga simulada (PID=$PID)"
sleep 15  # tiempo suficiente para que Prometheus recoja varias muestras

# Simular un Pod Not Ready
echo "Simulando PodNotReady..."
kubectl run pod-not-ready \
  -n "$NAMESPACE_APP" \
  --image=busybox \
  --restart=Never \
  --labels="test-alert=true" \
  -- sh -c "sleep 300" > /dev/null 2>&1 &

# Simular un certificado a punto de expirar
echo "Creando certificado con expiración en 1h..."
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

# Crear un Job fallido
echo "Creando BackupJobFailed..."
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

echo "Esperando 30 segundos para que Prometheus evalúe las reglas..."
sleep 30

echo
echo "Alertas generadas. Verifica en:"
echo "   - Prometheus:   http://localhost:9090/alerts"
echo "   - Alertmanager: http://localhost:9093/#/alerts"
echo
echo "Para detener la carga CPU/memoria, ejecuta:"
echo "   kill $PID"
```

---

## 4. Despliegue del entorno

```bash
kubectl apply -f k8s/cert-manager/
kubectl apply -f k8s/monitoring/
```

---

## 5. Validaciones y Queries

### Consultas PromQL útiles

| Objetivo                        | Query                                                                                |
| ------------------------------- | ------------------------------------------------------------------------------------ |
| CPU por pod                     | `sum(rate(container_cpu_usage_seconds_total{namespace="la-huella-8"}[1m])) by (pod)` |
| Memoria por pod                 | `sum(container_memory_working_set_bytes{namespace="la-huella-8"}) by (pod)`          |
| Jobs fallidos                   | `kube_job_failed{namespace="la-huella-8"}`                                           |
| Certificados próximos a expirar | `(certmanager_certificate_expiration_timestamp_seconds - time()) / 86400`            |

---

## 6. Limpieza del entorno

```bash
kubectl delete ns la-huella-8 --ignore-not-found
kubectl delete ns monitoring-8 --ignore-not-found
minikube delete
```

---

## 7. Troubleshooting

| Problema                     | Posible causa                 | Solución                                                                       |
| ---------------------------- | ----------------------------- | ------------------------------------------------------------------------------ |
| Prometheus sin métricas      | Error en RBAC o targets       | Revisar `prometheus-config-complete.yaml`                                      |
| kube-state-metrics Forbidden | Permisos RBAC incompletos     | Aplicar versión extendida del ClusterRole                                      |
| No aparecen alertas          | ConfigMap no recargado        | Ejecutar `curl -X POST http://localhost:9090/-/reload`                         |
| Certificados no expiran      | Falta métrica en cert-manager | Confirmar `certmanager_certificate_expiration_timestamp_seconds` en `/metrics` |

---


