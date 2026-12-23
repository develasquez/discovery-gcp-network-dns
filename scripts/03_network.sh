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

for p in $(projects_list); do
  # Sin compute.googleapis.com el proyecto no usa red GCP: SKIP sin error
  # (antes gcloud preguntaba si habilitarla y el barrido se quedaba ahi).
  api_disabled_skip "$p" compute.googleapis.com 03_network && continue
  networks_file="$OUT/${p}__networks.json"
  run_json "$networks_file" \
    gcloud compute networks list --project="$p" --format=json
  run_json "$OUT/${p}__subnetworks.json" \
    gcloud compute networks subnets list --project="$p" --regions=all --format=json
  run_json "$OUT/${p}__firewalls.json" \
    gcloud compute firewall-rules list --project="$p" --format=json
  run_json "$OUT/${p}__routes.json" \
    gcloud compute routes list --project="$p" --format=json
  run_json "$OUT/${p}__addresses_all.json" \
    gcloud compute addresses list --project="$p" --format=json
  run_json "$OUT/${p}__interconnects.json" \
    gcloud compute interconnects list --project="$p" --format=json

  # Reutiliza el JSON ya descargado para evitar una segunda llamada list.
  for n in $(python3 - "$networks_file" <<'PY'
import json,sys
try:
    data=json.load(open(sys.argv[1]))
except Exception:
    data=[]
if isinstance(data,dict): data=data.get("items",[])
for item in data if isinstance(data,list) else []:
    if item.get("name"): print(item["name"])
PY
  ); do
    run_json "$OUT/${p}__network_${n}_describe.json" \
      gcloud compute networks describe "$n" --project="$p" --format=json
  done

  # Estas listagens são agregadas: cada comando cobre todas as regiones.
  # Cloud NAT aparece dentro de cada Cloud Router, por isso no se consulta aparte.
  routers_file="$OUT/${p}__routers_all.json"
  run_json "$routers_file" \
    gcloud compute routers list --project="$p" --format=json
  run_json "$OUT/${p}__vpn_gateways_all.json" \
    gcloud compute vpn-gateways list --project="$p" --format=json
  run_json "$OUT/${p}__vpn_tunnels_all.json" \
    gcloud compute vpn-tunnels list --project="$p" --format=json
  run_json "$OUT/${p}__service_attachments_all.json" \
    gcloud compute service-attachments list --project="$p" --format=json

  # Conserva un archivo local por router/NAT sin volver a consultar Compute API.
  python3 - "$routers_file" "$OUT" "$p" <<'PY'
import json,os,sys
path,out,project=sys.argv[1:]
try:
    routers=json.load(open(path))
except Exception:
    routers=[]
if isinstance(routers,dict): routers=routers.get("items",[])
for router in routers if isinstance(routers,list) else []:
    region=router.get("region","").rstrip("/").split("/")[-1]
    name=router.get("name")
    if not name: continue
    nats=router.get("nats",[])
    if nats:
        target=os.path.join(out,f"{project}__nat_{region}__{name}.json")
        with open(target,"w") as f: json.dump(nats,f,indent=2)
PY
  log "03_network: proyecto $p procesado"
done

log "Red lista en $OUT"
