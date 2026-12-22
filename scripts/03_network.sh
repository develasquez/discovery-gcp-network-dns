#!/usr/bin/env bash
# 03_network.sh — VPC, subredes, peerings, Shared VPC, rutas, firewalls,
# Cloud Routers (BGP), HA VPN, Interconnect, PSC/PSA, NAT, server policies de red.
# Metadata clave: networks describe (peerings + sharedVpc + private google access),
# subnets (purpose, secondaryRanges, logConfig = VPC Flow Logs), routers (ASN +
# advertisedGroups/ranges -> verificar anuncio 35.199.192.0/19), tunnels (IKE, BGP peer).
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_common.sh
source "$SCRIPT_DIR/_common.sh"

OUT="$OUTPUT_DIR/network"
mkdir -p "$OUT"
REGIONS="$(regions_list)"

for p in $(projects_list); do
  # Sin compute.googleapis.com el proyecto no usa red GCP: SKIP sin error
  # (antes gcloud preguntaba si habilitarla y el barrido se quedaba ahi).
  api_disabled_skip "$p" compute.googleapis.com 03_network && continue
  run_json "$OUT/${p}__networks.json" \
    gcloud compute networks list --project="$p" --format=json
  run_json "$OUT/${p}__subnetworks.json" \
    gcloud compute networks subnets list --project="$p" --regions=all --format=json
  run_json "$OUT/${p}__firewalls.json" \
    gcloud compute firewall-rules list --project="$p" --format=json
  run_json "$OUT/${p}__routes.json" \
    gcloud compute routes list --project="$p" --format=json
  run_json "$OUT/${p}__addresses_global.json" \
    gcloud compute addresses list --project="$p" --global --format=json
  run_json "$OUT/${p}__interconnects.json" \
    gcloud compute interconnects list --project="$p" --format=json

  # Describe por red: peerings, Shared VPC (sharedVpcInfo), purpose, networkPeering ranges PSA
  for n in $(gcloud compute networks list --project="$p" --format='value(name)' 2>/dev/null); do
    run_json "$OUT/${p}__network_${n}_describe.json" \
      gcloud compute networks describe "$n" --project="$p" --format=json
  done

  # Recursos regionales por region
  for r in $REGIONS; do
    run_json "$OUT/${p}__routers_${r}.json" \
      gcloud compute routers list --project="$p" --regions="$r" --format=json
    run_json "$OUT/${p}__ha_vpn_gateways_${r}.json" \
      gcloud compute ha-vpn-gateways list --project="$p" --filter="region:$r" --format=json
    run_json "$OUT/${p}__vpn_tunnels_${r}.json" \
      gcloud compute vpn-tunnels list --project="$p" --regions="$r" --format=json
    run_json "$OUT/${p}__addresses_${r}.json" \
      gcloud compute addresses list --project="$p" --filter="region:$r" --format=json
    run_json "$OUT/${p}__service_attachments_${r}.json" \
      gcloud compute service-attachments list --project="$p" --regions="$r" --format=json
    for rt in $(gcloud compute routers list --project="$p" --regions="$r" --format='value(name)' 2>/dev/null); do
      run_json "$OUT/${p}__nat_${r}__${rt}.json" \
        gcloud compute routers nats list --project="$p" --region="$r" --router="$rt" --format=json
    done
  done
  log "03_network: proyecto $p procesado"
done

log "Red lista en $OUT"
