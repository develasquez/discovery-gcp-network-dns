#!/usr/bin/env bash
# 01_assets_org.sh — Cloud Asset Inventory a nivel organizacion.
# search-all-resources por bloque de tipos (metadata mas completa que list por proyecto)
# + snapshot opcional: a bucket GCS (ASSET_EXPORT_MODE=gcs) o a archivo local
# (ASSET_EXPORT_MODE=local, sin bucket). Ver config.env.example.
# Requiere permiso cloudasset.assets.searchAllResources sobre la organizacion.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_common.sh
source "$SCRIPT_DIR/_common.sh"

require_org
OUT="$OUTPUT_DIR/assets"
mkdir -p "$OUT"

# Bloques de tipos: si un tipo no existe en la org, SOLO falla ese archivo (ver errors.log).
asset_search() {
  local name="$1"; local types="$2"
  run_json "$OUT/${name}.json" \
    gcloud asset search-all-resources --scope="$ORG_ID" \
      --asset-types="$types" --read-mask='*' --page-size=500 --format=json
}

asset_search "compute_network" "compute.googleapis.com/Network,compute.googleapis.com/Subnetwork,compute.googleapis.com/Firewall,compute.googleapis.com/Router,compute.googleapis.com/Interconnect,compute.googleapis.com/InterconnectAttachment,compute.googleapis.com/HaVpnGateway,compute.googleapis.com/VpnTunnel,compute.googleapis.com/ExternalVpnGateway,compute.googleapis.com/Address,compute.googleapis.com/Route"
asset_search "dns" "dns.googleapis.com/ManagedZone,dns.googleapis.com/ResponsePolicy"
asset_search "dns_policies" "dns.googleapis.com/.*Policy.*"
asset_search "loadbalancers" "compute.googleapis.com/ForwardingRule,compute.googleapis.com/BackendService,compute.googleapis.com/TargetHttpProxy,compute.googleapis.com/TargetHttpsProxy,compute.googleapis.com/TargetSslProxy,compute.googleapis.com/TargetTcpProxy,compute.googleapis.com/TargetInstance,compute.googleapis.com/TargetPool,compute.googleapis.com/UrlMap,compute.googleapis.com/NetworkEndpointGroup,compute.googleapis.com/HealthCheck,compute.googleapis.com/SecurityPolicy"
asset_search "gke_instances_sql" "container.googleapis.com/Cluster,compute.googleapis.com/Instance,sqladmin.googleapis.com/Instance,alloydb.googleapis.com/Cluster"
asset_search "networksecurity" "networksecurity.googleapis.com/.*"
asset_search "org_hierarchy" "cloudresourcemanager.googleapis.com/Project,cloudresourcemanager.googleapis.com/Folder"

# Snapshot completo segun ASSET_EXPORT_MODE (resuelto en _common.sh):
#   gcs   -> `gcloud asset export` a bucket (requiere ASSET_EXPORT_BUCKET)
#   local -> SIN bucket: mismo snapshot a archivo local con search-all-resources
#            (gcloud asset export solo escribe a GCS/BigQuery, no a disco).
#            Solo requiere permisos de lectura; los archivos quedan en $OUT
#            para tomarlos de ahi. En orgs grandes puede ser un archivo grande.
#   none  -> se omite (quedan los search-all-resources por bloque de arriba).
case "${ASSET_EXPORT_MODE:-none}" in
  gcs)
    if [[ -z "${ASSET_EXPORT_BUCKET:-}" ]]; then
      echo "[ERROR] ASSET_EXPORT_MODE=gcs pero ASSET_EXPORT_BUCKET esta vacio: se omite el snapshot." >>"$ERROR_LOG"
      log "ASSET_EXPORT_MODE=gcs sin ASSET_EXPORT_BUCKET: se omite snapshot (definir bucket o usar ASSET_EXPORT_MODE=local)."
    else
      TS="$(date +%Y%m%d_%H%M%S)"
      run_json "$OUT/export_snapshot.log.json" \
        gcloud asset export --organization="$ORG_NUM" --content-type=resource \
          --output-gcs-uri="gs://${ASSET_EXPORT_BUCKET}/${ASSET_EXPORT_PREFIX}/${TS}/" --format=json
      log "Snapshot exportado a gs://${ASSET_EXPORT_BUCKET}/${ASSET_EXPORT_PREFIX}/${TS}/"
    fi
    ;;
  local)
    run_json "$OUT/export_snapshot_local.json" \
      gcloud asset search-all-resources --scope="$ORG_ID" \
        --read-mask='*' --page-size=500 --format=json
    log "Snapshot LOCAL (sin bucket) en $OUT/export_snapshot_local.json"
    ;;
  none)
    log "Sin snapshot de Asset Inventory (ASSET_EXPORT_MODE=none): quedan los search-all-resources por bloque en $OUT."
    ;;
  *)
    echo "[ERROR] ASSET_EXPORT_MODE invalido: '${ASSET_EXPORT_MODE}' (usar auto|local|gcs|none): se omite el snapshot." >>"$ERROR_LOG"
    log "ASSET_EXPORT_MODE invalido ('${ASSET_EXPORT_MODE}'): se omite snapshot. Usar auto|local|gcs|none."
    ;;
esac

log "Asset Inventory listo en $OUT"
