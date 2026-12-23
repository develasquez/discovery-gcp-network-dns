#!/usr/bin/env bash
# 06_gke_instances.sh — Clusters GKE (tipo de DNS: kube-dns vs Cloud DNS for GKE,
# NodeLocal DNSCache) e instancias GCE (detectar VMs Windows DNS/AD candidatas,
# IPs publicas, imagenes, tags, startup-scripts que puedan referenciar DNS).
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_common.sh
source "$SCRIPT_DIR/_common.sh"

OUT="$OUTPUT_DIR/gke_instances"
mkdir -p "$OUT"

for p in $(projects_list); do
  # GKE solo si container.googleapis.com esta habilitada; si no, SKIP sin error
  # (API apagada = servicio no en uso). Las instancias GCE van con su propio gate.
  if ! api_disabled_skip "$p" container.googleapis.com 06_gke; then
    # `list` sin location devuelve clusters regionales y zonales del proyecto.
    clusters_file="$OUT/${p}__gke_clusters_all.json"
    run_json "$clusters_file" \
      gcloud container clusters list --project="$p" --format=json

    # Reutiliza el resultado para describir solo clusters encontrados, sin
    # repetir list por cada una de las regiones globales.
    while IFS=$'\t' read -r c location; do
      [[ -z "$c" || -z "$location" ]] && continue
      run_json "$OUT/${p}__gke_cluster_${c}_describe.json" \
        gcloud container clusters describe "$c" --project="$p" --location="$location" --format=json
    done < <(python3 - "$clusters_file" <<'PY'
import json,sys
try:
    data=json.load(open(sys.argv[1]))
except Exception:
    data=[]
if isinstance(data,dict): data=data.get("clusters",data.get("items",[]))
for cluster in data if isinstance(data,list) else []:
    name=cluster.get("name","")
    location=cluster.get("location","")
    if name and location: print(f"{name}\t{location}")
PY
    )
  fi

  if ! api_disabled_skip "$p" compute.googleapis.com 06_instances; then
    # `instances list` usa la API agregada y devuelve todas las zonas.
    run_json "$OUT/${p}__instances_all.json" \
      gcloud compute instances list --project="$p" --format=json
  fi
  log "06_gke_instances: proyecto $p procesado"
done

log "GKE/instancias listos en $OUT"
