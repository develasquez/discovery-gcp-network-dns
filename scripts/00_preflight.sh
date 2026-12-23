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
# deriva del JSON ya obtenido para no repetir la llamada de proyectos).
if [[ -s "$OUTPUT_DIR/org/projects_list.json" ]]; then
  python3 - "$OUTPUT_DIR/org/projects_list.json" <<'PY' | filter_projects >"$OUTPUT_DIR/projects.txt"
import json,sys
try:
    data=json.load(open(sys.argv[1]))
except Exception:
    data=[]
if isinstance(data,dict): data=data.get("projects",data.get("items",[]))
for project in data if isinstance(data,list) else []:
    if project.get("projectId"): print(project["projectId"])
PY
else
  gcloud projects list --format='value(projectId)' </dev/null 2>/dev/null | filter_projects >"$OUTPUT_DIR/projects.txt" || true
fi
log "Proyectos a barrer en projects.txt (excluidos en errors/skipped.log): $(grep -cvE '^\s*(#|$)' "$OUTPUT_DIR/projects.txt" 2>/dev/null || echo 0)"

# APIs relevantes habilitadas por proyecto (clave para detectar proyectos con DNS "huérfano").
# Se consulta una vez por proyecto y se reutiliza el cache en las fases 03-06.
: >"$OUTPUT_DIR/org/services_enabled.tsv"
mkdir -p "$OUTPUT_DIR/cache"
for p in $(projects_list); do
  echo "== $p" >>"$OUTPUT_DIR/org/services_enabled.tsv"
  cache="$OUTPUT_DIR/cache/services_${p}.txt"
  if gcloud services list --project="$p" --enabled \
    --filter='config.name:(dns.googleapis.com OR compute.googleapis.com OR container.googleapis.com)' \
    --format='value(config.name)' </dev/null >"$cache.tmp" 2>>"$OUTPUT_DIR/errors/services_enabled.err"; then
    mv "$cache.tmp" "$cache"
    sed 's/^/  /' "$cache" >>"$OUTPUT_DIR/org/services_enabled.tsv"
  else
    rm -f "$cache.tmp"
    touch "$cache.failed"
  fi
done

log "Preflight OK. Revisa $OUTPUT_DIR/errors/errors.log si hubo permisos denegados."
