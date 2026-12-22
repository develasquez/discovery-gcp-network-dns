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
REGIONS="$(regions_list)"
ZONES="$(zones_list)"

for p in $(projects_list); do
  # GKE solo si container.googleapis.com esta habilitada; si no, SKIP sin error
  # (API apagada = servicio no en uso). Las instancias GCE van con su propio gate.
  if ! api_disabled_skip "$p" container.googleapis.com 06_gke; then
    # Clusters por region (cubre zonales y regionales)
    for r in $REGIONS; do
      run_json "$OUT/${p}__gke_clusters_${r}.json" \
        gcloud container clusters list --project="$p" --region="$r" --format=json
    done

    # Describe de clusters detectados: campos clusterDns / dnsCache / masterAuth, networkConfig
    for r in $REGIONS; do
      for c in $(gcloud container clusters list --project="$p" --region="$r" --format='value(name)' 2>/dev/null); do
        run_json "$OUT/${p}__gke_cluster_${c}_describe.json" \
          gcloud container clusters describe "$c" --project="$p" --region="$r" --format=json
      done
    done
  fi

  if ! api_disabled_skip "$p" compute.googleapis.com 06_instances; then
    # Instancias por zona (metadata completa: imagen Windows? tags dns/ad? external IP?)
    for zn in $ZONES; do
      run_json "$OUT/${p}__instances_${zn}.json" \
        gcloud compute instances list --project="$p" --filter="zone:$zn" --format=json
    done
  fi
  log "06_gke_instances: proyecto $p procesado"
done

log "GKE/instancias listos en $OUT"
