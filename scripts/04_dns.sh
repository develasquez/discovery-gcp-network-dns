#!/usr/bin/env bash
# 04_dns.sh — Cloud DNS: managed zones (publicas/privadas/peering/forwarding),
# records por zona, server policies (inbound/outbound forwarding + DNS Armor),
# response policies (RPZ), DNSSEC y logging por zona, quotas del proyecto.
# Proyectos sin dns.googleapis.com se saltan sin error (API apagada = servicio
# no en uso): quedan en errors/skipped.log, no en errors/errors.log.
#
# OJO volumen: record-sets puede ser grande. Ajusta MAX_RECORDS_PER_ZONE (default 10000).
# Para zonas AD legadas de 15-20 anos esto es justamente el levantamiento necesario.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_common.sh
source "$SCRIPT_DIR/_common.sh"

OUT="$OUTPUT_DIR/dns"
mkdir -p "$OUT/records"
MAX_RECORDS_PER_ZONE="${MAX_RECORDS_PER_ZONE:-10000}"

# Extrae nombres del JSON ya guardado; evita volver a consultar listas por API.
json_names() {
  python3 - "$1" <<'PY'
import json,sys
try:
    data=json.load(open(sys.argv[1]))
except Exception:
    data=[]
if isinstance(data,dict): data=data.get("items",data.get("policies",data.get("responsePolicies",data.get("managedZones",[]))))
for item in data if isinstance(data,list) else []:
    if item.get("name"): print(item["name"])
PY
}

for p in $(projects_list); do
  api_disabled_skip "$p" dns.googleapis.com 04_dns && continue
  run_json "$OUT/${p}__project_info.json" gcloud dns project-info describe "$p" --format=json
  run_json "$OUT/${p}__zones_list.json" \
    gcloud dns managed-zones list --project="$p" --format=json
  run_json "$OUT/${p}__policies_list.json" \
    gcloud dns policies list --project="$p" --format=json
  run_json "$OUT/${p}__response_policies_list.json" \
    gcloud dns response-policies list --project="$p" --format=json

  # Server policies (inbound: subredes que consultan; outbound: forwarding a on-prem).
  # Revisar en el describe campos de seguridad/protective (DNS Armor) y targetNameServers.
  for pol in $(json_names "$OUT/${p}__policies_list.json"); do
    run_json "$OUT/${p}__policy_${pol}_describe.json" \
      gcloud dns policies describe "$pol" --project="$p" --format=json
  done

  # Response policies + reglas
  for rp in $(json_names "$OUT/${p}__response_policies_list.json"); do
    run_json "$OUT/${p}__response_policy_${rp}_describe.json" \
      gcloud dns response-policies describe "$rp" --project="$p" --format=json
  done

  # Describe + records por zona
  for z in $(json_names "$OUT/${p}__zones_list.json"); do
    run_json "$OUT/${p}__zone_${z}_describe.json" \
      gcloud dns managed-zones describe "$z" --project="$p" --format=json
    run_json "$OUT/records/${p}__${z}__records.json" \
      gcloud dns record-sets list --project="$p" --zone="$z" --limit="$MAX_RECORDS_PER_ZONE" --format=json
  done
  log "04_dns: proyecto $p procesado"
done

log "DNS listo en $OUT (records en $OUT/records)"
