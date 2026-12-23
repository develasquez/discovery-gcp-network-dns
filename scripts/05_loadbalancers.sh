#!/usr/bin/env bash
# 05_loadbalancers.sh — Balanceadores de carga (todos los tipos), backend services,
# url maps, proxies, certificados SSL/mTLS, health checks, Cloud Armor (securityPolicy),
# NEGs (GKE) y direcciones (IPs publicas expuestas = superficie de bypass por IP).
# El resumen/tipificacion automatica vive en summarize_inventory.py.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_common.sh
source "$SCRIPT_DIR/_common.sh"

OUT="$OUTPUT_DIR/lbs"
mkdir -p "$OUT"

for p in $(projects_list); do
  # Los balanceadores son recursos compute: sin la API, SKIP sin error.
  api_disabled_skip "$p" compute.googleapis.com 05_loadbalancers && continue
  # Las listas agregadas incluyen recursos globales y regionales en una llamada.
  run_json "$OUT/${p}__forwarding_rules_all.json" \
    gcloud compute forwarding-rules list --project="$p" --format=json
  run_json "$OUT/${p}__backend_services_all.json" \
    gcloud compute backend-services list --project="$p" --format=json
  run_json "$OUT/${p}__url_maps_all.json" \
    gcloud compute url-maps list --project="$p" --format=json
  run_json "$OUT/${p}__target_http_proxies.json" \
    gcloud compute target-http-proxies list --project="$p" --format=json
  run_json "$OUT/${p}__target_https_proxies.json" \
    gcloud compute target-https-proxies list --project="$p" --format=json
  run_json "$OUT/${p}__target_ssl_proxies.json" \
    gcloud compute target-ssl-proxies list --project="$p" --format=json
  run_json "$OUT/${p}__target_tcp_proxies.json" \
    gcloud compute target-tcp-proxies list --project="$p" --format=json
  run_json "$OUT/${p}__target_instances_global.json" \
    gcloud compute target-instances list --project="$p" --format=json
  run_json "$OUT/${p}__target_pools_all.json" \
    gcloud compute target-pools list --project="$p" --format=json
  run_json "$OUT/${p}__health_checks.json" \
    gcloud compute health-checks list --project="$p" --format=json
  run_json "$OUT/${p}__ssl_policies.json" \
    gcloud compute ssl-policies list --project="$p" --format=json
  run_json "$OUT/${p}__ssl_certificates.json" \
    gcloud compute ssl-certificates list --project="$p" --format=json
  run_json "$OUT/${p}__security_policies.json" \
    gcloud compute security-policies list --project="$p" --format=json

  # NEGs (GKE / serverless): una lista agregada cubre todas las zonas/regiones.
  if [[ "${SKIP_NEG:-0}" != "1" ]]; then
    run_json "$OUT/${p}__negs_all.json" \
      gcloud compute network-endpoint-groups list --project="$p" --format=json
  fi
  log "05_loadbalancers: proyecto $p procesado"
done

log "Load balancers listos en $OUT (SKIP_NEG=1 omite NEGs por zona)"
