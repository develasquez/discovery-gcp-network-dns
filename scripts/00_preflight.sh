#!/usr/bin/env bash
# 00_preflight.sh — valida cuenta, permisos base y genera projects.txt
# Requiere: ORG_ID (numerico u organizations/<id>)
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_common.sh
source "$SCRIPT_DIR/_common.sh"

require_org
log "Preflight: cuenta=$(gcloud config get-value account 2>/dev/null) org=$ORG_ID output=$OUTPUT_DIR"

run_json "$OUTPUT_DIR/org/organizations_describe.json" \
  gcloud organizations describe "$ORG_NUM" --format=json

run_json "$OUTPUT_DIR/org/folders_first_level.json" \
  gcloud resource-manager folders list --organization="$ORG_NUM" --format=json

# Proyectos accesibles (lista plana). Para jerarquia completa usar Asset Inventory (01).
run_json "$OUTPUT_DIR/org/projects_list.json" gcloud projects list --format=json
# projects.txt = proyectos EFECTIVOS a barrer (sin los de SKIP_PROJECT_PATTERNS;
# la lista completa queda en org/projects_list.json).
gcloud projects list --format='value(projectId)' </dev/null 2>/dev/null | filter_projects >"$OUTPUT_DIR/projects.txt" || true
log "Proyectos a barrer en projects.txt (excluidos en errors/skipped.log): $(grep -cvE '^\s*(#|$)' "$OUTPUT_DIR/projects.txt" 2>/dev/null || echo 0)"

# APIs relevantes habilitadas por proyecto (clave para detectar proyectos con DNS "huérfano")
: >"$OUTPUT_DIR/org/services_enabled.tsv"
for p in $(projects_list); do
  echo "== $p" >>"$OUTPUT_DIR/org/services_enabled.tsv"
  gcloud services list --project="$p" --enabled \
    --filter='name:(dns.googleapis.com OR compute.googleapis.com OR container.googleapis.com OR networksecurity.googleapis.com OR servicenetworking.googleapis.com OR cloudasset.googleapis.com OR alloydb.googleapis.com OR sqladmin.googleapis.com)' \
    --format='value(name)' </dev/null 2>>"$OUTPUT_DIR/errors/services_enabled.err" \
    | sed "s/^/  /" >>"$OUTPUT_DIR/org/services_enabled.tsv" || true
done

log "Preflight OK. Revisa $OUTPUT_DIR/errors/errors.log si hubo permisos denegados."
