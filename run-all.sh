#!/usr/bin/env bash
# run-all.sh — UNICO comando para ejecutar todo el discovery GCP Network/DNS.
#
# Uso:
#   cp config.env.example config.env   # completar ORG_ID y demas parametros
#   ./run-all.sh
#   ./run-all-local.sh   # variante SIN bucket (snapshot local, sin permisos Storage)
#
# Toda la parametrizacion vive en config.env (ver config.env.example).
# Ejecuta 00..06 + resumen automatico. START_AT=04 en config.env re-corre
# desde una fase puntual sin repetir el barrido completo.
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/_common.sh
source "$ROOT_DIR/scripts/_common.sh"

require_org
if [[ "${OUTPUT_MODE:-timestamp}" == "timestamp" ]]; then
  export OUTPUT_DIR="$OUTPUT_BASE_DIR/$(date +%Y%m%d_%H%M%S)"
else
  export OUTPUT_DIR="${OUTPUT_DIR:-$OUTPUT_BASE_DIR}"
fi
mkdir -p "$OUTPUT_DIR/logs" "$OUTPUT_DIR/errors"
# Re-apuntar el log al directorio final ( _common creo el default )
touch "$OUTPUT_DIR/errors/errors.log"
log "Discovery completo -> $OUTPUT_DIR (ORG_ID=$ORG_ID, config=$CONFIG_FILE)"

run_step() {
  local num="$1"; local script="$2"
  if [[ -n "${START_AT:-}" && "$num" < "$START_AT" ]]; then
    log "Salto $script (START_AT=$START_AT)"; return 0
  fi
  log "=== Ejecutando $script ==="
  bash "$ROOT_DIR/scripts/$script" || log "WARN: $script termino con errores (revisar $OUTPUT_DIR/errors/errors.log)"
}

run_step 00 00_preflight.sh
run_step 01 01_assets_org.sh
run_step 02 02_projects_iam_orgpol.sh
run_step 03 03_network.sh
run_step 04 04_dns.sh
run_step 05 05_loadbalancers.sh
run_step 06 06_gke_instances.sh

if [[ -f "$ROOT_DIR/scripts/summarize_inventory.py" ]]; then
  log "=== Resumen automatico ==="
  python3 "$ROOT_DIR/scripts/summarize_inventory.py" "$OUTPUT_DIR" || log "WARN: summarize_inventory.py fallo"
fi

log "LISTO. Salida en: $OUTPUT_DIR"
log "Errores/permisos: $OUTPUT_DIR/errors/errors.log"
log "Proyectos saltados (API no habilitada = servicio no en uso, sin error): $OUTPUT_DIR/errors/skipped.log"
echo
if [[ "${ASSET_EXPORT_MODE:-none}" == "local" ]]; then
  echo "Modo LOCAL (sin bucket): todos los archivos quedaron en $OUTPUT_DIR"
  echo "Para llevarselos, empaquetar con:"
  echo "  tar -czf \"$(dirname "$OUTPUT_DIR")/discovery-$(basename "$OUTPUT_DIR").tar.gz\" -C \"$(dirname "$OUTPUT_DIR")\" \"$(basename "$OUTPUT_DIR")\""
fi
echo "Siguiente paso (pivot on-premise/GCP por pais): correr scripts/07_resolution_tests.sh"
echo "en al menos 1 host por pais/oficina representativa y 1 VM GCE por region usada."
