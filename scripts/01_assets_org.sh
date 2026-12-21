#!/usr/bin/env bash
# 01_assets_org.sh — Cloud Asset Inventory a nivel organizacion.
# search-all-resources por bloque de tipos (metadata mas completa que list por proyecto)
# + export snapshot opcional a GCS si defines ASSET_EXPORT_BUCKET.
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
      --asset-types="$types" --read-mask='*' --page-size=100 --format=json
}

asset_search "compute_network" "compute.googleapis.com/Network,compute.googleapis.com/Subnetwork,compute.googleapis.com/Firewall,compute.googleapis.com/Router,compute.googleapis.com/Interconnect,compute.googleapis.com/InterconnectAttachment,compute.googleapis.com/HaVpnGateway,compute.googleapis.com/VpnTunnel,compute.googleapis.com/ExternalVpnGateway,compute.googleapis.com/Address,compute.googleapis.com/Route"
asset_search "dns" "dns.googleapis.com/ManagedZone,dns.googleapis.com/ResponsePolicy"
asset_search "dns_policies" "dns.googleapis.com/.*Policy.*"
asset_search "loadbalancers" "compute.googleapis.com/ForwardingRule,compute.googleapis.com/BackendService,compute.googleapis.com/TargetHttpProxy,compute.googleapis.com/TargetHttpsProxy,compute.googleapis.com/TargetSslProxy,compute.googleapis.com/TargetTcpProxy,compute.googleapis.com/TargetInstance,compute.googleapis.com/TargetPool,compute.googleapis.com/UrlMap,compute.googleapis.com/NetworkEndpointGroup,compute.googleapis.com/HealthCheck,compute.googleapis.com/SecurityPolicy"
asset_search "gke_instances_sql" "container.googleapis.com/Cluster,compute.googleapis.com/Instance,sqladmin.googleapis.com/Instance,alloydb.googleapis.com/Cluster"
asset_search "networksecurity" "networksecurity.googleapis.com/.*"
asset_search "org_hierarchy" "cloudresourcemanager.googleapis.com/Project,cloudresourcemanager.googleapis.com/Folder"

# Snapshot completo (opcional, requiere bucket y permiso cloudasset.assets.exportBigQuery / export)
if [[ -n "${ASSET_EXPORT_BUCKET:-}" ]]; then
  TS="$(date +%Y%m%d_%H%M%S)"
  run_json "$OUT/export_snapshot.log.json" \
    gcloud asset export --organization="$ORG_NUM" --content-type=resource \
      --output-gcs-uri="gs://${ASSET_EXPORT_BUCKET}/${ASSET_EXPORT_PREFIX}/${TS}/" --format=json
  log "Snapshot exportado a gs://${ASSET_EXPORT_BUCKET}/${ASSET_EXPORT_PREFIX}/${TS}/"
else
  log "ASSET_EXPORT_BUCKET no definido: se omite export snapshot (solo search-all-resources)."
fi

log "Asset Inventory listo en $OUT"
