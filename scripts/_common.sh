#!/usr/bin/env bash
# _common.sh — helpers compartidos + carga del UNICO archivo de configuracion.
#
# Parametrizacion (un solo lugar): <raiz>/config.env
#   cp config.env.example config.env  &&  editar ORG_ID y demas variables
# Si no existe config.env, se usan los defaults de config.env.example.
# Todos los collectors son READ-ONLY (list/describe/get/search): nunca mutan.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

# --- Carga de configuracion (config.env tiene prioridad sobre .example) ---
# ASSET_EXPORT_MODE puede venir forzado por entorno (lo hace run-all-local.sh):
# se preserva para que config.env no lo pise.
_PRE_ASSET_EXPORT_MODE="${ASSET_EXPORT_MODE:-}"
CONFIG_FILE="${CONFIG_FILE:-$TOOL_DIR/config.env}"
if [[ -f "$CONFIG_FILE" ]]; then
  set -a; # shellcheck disable=SC1090
  source "$CONFIG_FILE"; set +a
elif [[ -f "$TOOL_DIR/config.env.example" ]]; then
  set -a; # shellcheck disable=SC1090
  source "$TOOL_DIR/config.env.example"; set +a
fi

# --- Defaults centralizados (solo si config no define la variable) ---
ORG_ID="${ORG_ID:-}"
OUTPUT_MODE="${OUTPUT_MODE:-timestamp}"
OUTPUT_BASE_DIR="${OUTPUT_BASE_DIR:-$TOOL_DIR/discovery-outputs}"
OUTPUT_DIR="${OUTPUT_DIR:-$TOOL_DIR/discovery-outputs}"
PROJECTS_FILE="${PROJECTS_FILE:-}"
ASSET_EXPORT_BUCKET="${ASSET_EXPORT_BUCKET:-}"
ASSET_EXPORT_PREFIX="${ASSET_EXPORT_PREFIX:-gcp-network-dns-discovery}"
# Modo efectivo del snapshot de Asset Inventory (ver config.env.example):
#   auto = gcs si hay bucket, si no none | local = archivo en disco, sin GCS
ASSET_EXPORT_MODE="${_PRE_ASSET_EXPORT_MODE:-${ASSET_EXPORT_MODE:-auto}}"
ASSET_EXPORT_MODE="$(printf '%s' "$ASSET_EXPORT_MODE" | tr '[:upper:]' '[:lower:]')"
case "$ASSET_EXPORT_MODE" in
  auto) if [[ -n "$ASSET_EXPORT_BUCKET" ]]; then ASSET_EXPORT_MODE="gcs"; else ASSET_EXPORT_MODE="none"; fi ;;
esac
MAX_RECORDS_PER_ZONE="${MAX_RECORDS_PER_ZONE:-10000}"
SKIP_NEG="${SKIP_NEG:-0}"
START_AT="${START_AT:-}"
export ORG_ID OUTPUT_MODE OUTPUT_BASE_DIR OUTPUT_DIR PROJECTS_FILE \
  ASSET_EXPORT_BUCKET ASSET_EXPORT_PREFIX ASSET_EXPORT_MODE \
  MAX_RECORDS_PER_ZONE SKIP_NEG START_AT

mkdir -p "$OUTPUT_DIR/logs" "$OUTPUT_DIR/errors"
ERROR_LOG="$OUTPUT_DIR/errors/errors.log"
touch "$ERROR_LOG"

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$OUTPUT_DIR/logs/run.log"; }

# run_json <archivo_salida> <comando...>
# Guarda stdout (JSON) en el archivo y stderr en <archivo>.err. Nunca aborta el colector:
# un permiso denegado en un proyecto no debe detener el barrido de los demas.
run_json() {
  local out="$1"; shift
  mkdir -p "$(dirname "$out")"
  if "$@" >"$out" 2>"$out.err"; then
    return 0
  else
    local rc=$?
    echo "[ERROR rc=$rc] $*  -> $out (ver $out.err)" >>"$ERROR_LOG"
    log "ERROR (rc=$rc): $* -> $out"
    return 0
  fi
}

# Lista de proyectos a barrer (en orden):
#  1) $PROJECTS_FILE de config.env, si existe
#  2) $OUTPUT_DIR/projects.txt (lo genera 00_preflight.sh)
#  3) respaldo: todos los proyectos accesibles para la cuenta activa
projects_list() {
  if [[ -n "${PROJECTS_FILE:-}" && -s "$PROJECTS_FILE" ]]; then
    grep -vE '^\s*(#|$)' "$PROJECTS_FILE"
  elif [[ -s "$OUTPUT_DIR/projects.txt" ]]; then
    grep -vE '^\s*(#|$)' "$OUTPUT_DIR/projects.txt"
  else
    gcloud projects list --format='value(projectId)' 2>/dev/null
  fi
}

regions_list() {
  local cache="$OUTPUT_DIR/regions.txt"
  if [[ ! -s "$cache" ]]; then
    gcloud compute regions list --format='value(name)' 2>/dev/null >"$cache" || true
  fi
  cat "$cache"
}

zones_list() {
  local cache="$OUTPUT_DIR/zones.txt"
  if [[ ! -s "$cache" ]]; then
    gcloud compute zones list --format='value(name)' 2>/dev/null >"$cache" || true
  fi
  cat "$cache"
}

require_org() {
  if [[ -z "${ORG_ID:-}" ]]; then
    echo "ERROR: ORG_ID no esta definido en $CONFIG_FILE" >&2
    echo "       Copia config.env.example a config.env y completa ORG_ID" >&2
    echo "       (obtenelo con: gcloud organizations list --format='value(ID)')" >&2
    exit 1   # fail-fast: sin ORG_ID no tiene sentido barrer proyectos
  fi
  case "$ORG_ID" in
    organizations/*) ORG_NUM="${ORG_ID#organizations/}" ;;
    *) ORG_NUM="$ORG_ID"; ORG_ID="organizations/$ORG_ID" ;;
  esac
  export ORG_ID ORG_NUM
}
