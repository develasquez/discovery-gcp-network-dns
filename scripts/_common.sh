#!/usr/bin/env bash
# _common.sh — helpers compartidos + carga del UNICO archivo de configuracion.
#
# Parametrizacion (un solo lugar): <raiz>/config.env
#   cp config.env.example config.env  &&  editar ORG_ID y demas variables
# Si no existe config.env, se usan los defaults de config.env.example.
# Todos los collectors son READ-ONLY (list/describe/get/search): nunca mutan.

set -uo pipefail

# NUNCA interactivo: sin esto, gcloud puede quedarse esperando en un prompt
# (ej. "habilitar la API compute.googleapis.com?") y el barrido se congela.
export CLOUDSDK_CORE_DISABLE_PROMPTS=1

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
SKIP_PROJECT_PATTERNS="${SKIP_PROJECT_PATTERNS:-}"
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
GCLOUD_MIN_INTERVAL_SECONDS="${GCLOUD_MIN_INTERVAL_SECONDS:-0.5}"
GCLOUD_MAX_RETRIES="${GCLOUD_MAX_RETRIES:-3}"
export ORG_ID OUTPUT_MODE OUTPUT_BASE_DIR OUTPUT_DIR PROJECTS_FILE SKIP_PROJECT_PATTERNS \
  ASSET_EXPORT_BUCKET ASSET_EXPORT_PREFIX ASSET_EXPORT_MODE \
  MAX_RECORDS_PER_ZONE SKIP_NEG START_AT GCLOUD_MIN_INTERVAL_SECONDS GCLOUD_MAX_RETRIES

mkdir -p "$OUTPUT_DIR/logs" "$OUTPUT_DIR/errors"
ERROR_LOG="$OUTPUT_DIR/errors/errors.log"
# Skips sin error: API no habilitada = servicio no en uso (no es un fallo).
SKIPPED_LOG="$OUTPUT_DIR/errors/skipped.log"
touch "$ERROR_LOG" "$SKIPPED_LOG"

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$OUTPUT_DIR/logs/run.log"; }

# Limita el ritmo de inicio de todas las llamadas gcloud. El barrido es
# secuencial para no crear rafagas contra cuotas por usuario/proyecto.
gcloud() {
  sleep "${GCLOUD_MIN_INTERVAL_SECONDS:-0.5}"
  command gcloud "$@"
}

# run_json <archivo_salida> <comando...>
# Guarda stdout (JSON) en el archivo y stderr en <archivo>.err. Nunca aborta el colector:
# un permiso denegado en un proyecto no debe detener el barrido de los demas.
# Resultados vacios no generan archivo: un "[]" (sin recursos) se descarta, igual
# que un JSON vacio tras un fallo (la evidencia queda en el .err).
# stdin cerrado (/dev/null): ningun comando puede quedarse esperando input/prompt.
# Si el fallo es "API no habilitada" (servicio no en uso en ese proyecto) se
# registra como SKIP en errors/skipped.log, NO como error.
run_json() {
  local out="$1"; shift
  local attempt=0 max_retries="${GCLOUD_MAX_RETRIES:-3}" rc=0 delay jitter
  mkdir -p "$(dirname "$out")"
  while :; do
    attempt=$((attempt + 1))
    if "$@" </dev/null >"$out" 2>"$out.err"; then
      rc=0
      break
    else
      rc=$?
    fi
    if [[ "$attempt" -gt "$max_retries" ]] || ! grep -qiE '429|RESOURCE_EXHAUSTED|rateLimitExceeded|userRateLimitExceeded|quotaExceeded|500|502|503|504|UNAVAILABLE|INTERNAL|timed out|connection reset' "$out.err" 2>/dev/null; then
      break
    fi
    if grep -qiE '429|RESOURCE_EXHAUSTED|rateLimitExceeded|userRateLimitExceeded|quotaExceeded' "$out.err" 2>/dev/null; then
      delay=$((30 * (1 << (attempt - 1))))
    else
      delay=$((2 * (1 << (attempt - 1))))
    fi
    (( delay > 120 )) && delay=120
    jitter=$((RANDOM % 6))
    log "Reintento $attempt/$max_retries en $((delay + jitter))s por error transitorio (rc=$rc): $*"
    sleep "$((delay + jitter))"
  done
  if [[ "$rc" -eq 0 ]]; then
    # Sin recursos no se crea archivo: [] = lista vacia (ej. proyecto sin redes),
    # no evidencia. Se borra el JSON (y el .err si quedo vacio).
    if [[ ! -s "$out" ]] || { [[ $(wc -c <"$out") -le 32 ]] && [[ "$(tr -d '[:space:]' <"$out")" == "[]" ]]; }; then
      rm -f "$out"
      [[ -s "$out.err" ]] || rm -f "$out.err"
    fi
    return 0
  fi
  # En fallo tampoco se deja un JSON vacio huerfano: la evidencia es el .err.
  [[ -s "$out" ]] || rm -f "$out"
  if grep -qiE 'not enabled|accessNotConfigured|SERVICE_DISABLED|has not been used|is disabled' "$out.err" 2>/dev/null; then
    echo "[SKIP api-disabled] $*  -> $out (API no habilitada = servicio no en uso; ver $out.err)" >>"$SKIPPED_LOG"
    log "SKIP (API no habilitada, servicio no en uso): $*"
  else
    echo "[ERROR rc=$rc] $*  -> $out (ver $out.err)" >>"$ERROR_LOG"
    log "ERROR (rc=$rc): $* -> $out"
  fi
  return 0
}

# api_enabled <proyecto> <api>: exito (0) si la API esta habilitada en el proyecto.
# Si `services list` mismo falla (ej. sin permiso serviceusage), se asume habilitada
# y se intenta la recoleccion: el error real lo clasifica run_json.
api_enabled() {
  local proj="$1" api="$2" cache="$OUTPUT_DIR/cache/services_${1}.txt" out="" rc=0
  if [[ -f "$cache" ]]; then
    grep -qxF "$api" "$cache"
    return $?
  fi
  if [[ -f "$cache.failed" ]]; then
    # Si Service Usage no se pudo consultar, intenta la recoleccion y deja que
    # run_json registre el error concreto del servicio correspondiente.
    return 0
  fi
  mkdir -p "$(dirname "$cache")"
  out="$(gcloud services list --project="$proj" --enabled \
    --filter='config.name:(dns.googleapis.com OR compute.googleapis.com OR container.googleapis.com)' \
    --format='value(config.name)' </dev/null 2>/dev/null)" || rc=$?
  if [[ $rc -ne 0 ]]; then
    touch "$cache.failed"
    return 0
  fi
  printf '%s\n' "$out" >"$cache"
  grep -qxF "$api" "$cache"
}

# api_disabled_skip <proyecto> <api> <fase>: API apagada = servicio no en uso.
# Devuelve 0 si hay que SALTAR el proyecto para esa fase (ya registrado como
# SKIP en errors/skipped.log, sin error) y 1 si la API esta habilitada.
# Uso tipico:  api_disabled_skip "$p" compute.googleapis.com 03_network && continue
api_disabled_skip() {
  local proj="$1" api="$2" fase="${3:-colector}"
  api_enabled "$proj" "$api" && return 1
  echo "[SKIP api-disabled] $fase $proj: $api no habilitada (servicio no en uso)" >>"$SKIPPED_LOG"
  log "SKIP $fase $proj: $api no habilitada (servicio no en uso, no es error)"
  return 0
}

# project_skipped <projectId>: exito (0) si el proyecto debe saltarse segun
# SKIP_PROJECT_PATTERNS (config.env). Cada termino separado por espacios:
#   - sin '*': coincide si es prefijo o sufijo del project ID
#     (ej. "sys-" salta sys-123..., "gen-lang-client" salta gen-lang-client-...)
#   - con '*': glob sobre el project ID completo (ej. "*lang*", "*-dev")
# Vacio = no se salta ninguno.
project_skipped() {
  local p="$1" pat had_noglob=0
  [[ -z "${SKIP_PROJECT_PATTERNS:-}" ]] && return 1
  case "$-" in *f*) had_noglob=1 ;; *) set -f ;; esac  # -f: no expandir globs de la lista
  for pat in $SKIP_PROJECT_PATTERNS; do
    if [[ "$pat" == *'*'* ]]; then
      case "$p" in $pat) [[ $had_noglob -eq 0 ]] && set +f; return 0 ;; esac
    else
      case "$p" in "$pat"*|*"$pat") [[ $had_noglob -eq 0 ]] && set +f; return 0 ;; esac
    fi
  done
  [[ $had_noglob -eq 0 ]] && set +f
  return 1
}

# filter_projects: lee project IDs por stdin y emite solo los no excluidos.
# Los excluidos quedan en errors/skipped.log (sin deduplicar stdout de la lista:
# projects_list se captura con $(), por eso aqui NO se usa log()).
filter_projects() {
  local p entry
  while IFS= read -r p || [[ -n "$p" ]]; do
    [[ -z "$p" ]] && continue
    if project_skipped "$p"; then
      entry="[SKIP proyecto-excluido] $p (SKIP_PROJECT_PATTERNS)"
      grep -qxF "$entry" "$SKIPPED_LOG" 2>/dev/null || echo "$entry" >>"$SKIPPED_LOG"
    else
      echo "$p"
    fi
  done
  return 0
}

# Lista de proyectos a barrer (en orden), ya sin los excluidos por
# SKIP_PROJECT_PATTERNS:
#  1) $PROJECTS_FILE de config.env, si existe
#  2) $OUTPUT_DIR/projects.txt (lo genera 00_preflight.sh, ya filtrado)
#  3) respaldo: todos los proyectos accesibles para la cuenta activa
projects_list() {
  if [[ -n "${PROJECTS_FILE:-}" && -s "$PROJECTS_FILE" ]]; then
    grep -vE '^\s*(#|$)' "$PROJECTS_FILE"
  elif [[ -s "$OUTPUT_DIR/projects.txt" ]]; then
    grep -vE '^\s*(#|$)' "$OUTPUT_DIR/projects.txt"
  else
    gcloud projects list --format='value(projectId)' </dev/null 2>/dev/null
  fi | filter_projects
}

regions_list() {
  local cache="$OUTPUT_DIR/regions.txt"
  if [[ ! -s "$cache" ]]; then
    gcloud compute regions list --format='value(name)' </dev/null 2>/dev/null >"$cache" || true
  fi
  cat "$cache"
}

zones_list() {
  local cache="$OUTPUT_DIR/zones.txt"
  if [[ ! -s "$cache" ]]; then
    gcloud compute zones list --format='value(name)' </dev/null 2>/dev/null >"$cache" || true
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
