#!/usr/bin/env bash
# 02_projects_iam_orgpol.sh — IAM y Organization Policies con foco DNS/red.
# Busca: quien puede crear zonas DNS (dns.admin / Editor / Owner), deny policies,
# org policies que restrinjan creacion de redes/DNS, bindings a nivel org/folder/project.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_common.sh
source "$SCRIPT_DIR/_common.sh"

require_org
OUT="$OUTPUT_DIR/iam"
mkdir -p "$OUT"

run_json "$OUT/org_iam_policy.json" gcloud organizations get-iam-policy "$ORG_NUM" --format=json
run_json "$OUT/org_policies.json" \
  gcloud resource-manager org-policies list --organization="$ORG_NUM" --format=json

# Deny policies a nivel organizacion (guardarrailes tipo "nadie crea zonas fuera del hub")
run_json "$OUT/org_deny_policies.json" \
  gcloud iam policies list \
    --attachment-point="cloudresourcemanager.googleapis.com/organizations/${ORG_NUM}" \
    --kind=denypolicies --format=json

# Roles custom que contengan permisos DNS/red
run_json "$OUT/custom_roles_org.json" gcloud iam roles list --organization="$ORG_NUM" --format=json

# IAM por proyecto (completo) + filtro util de bindings DNS (roles/dns.*)
: >"$OUT/project_iam_bindings_dns.tsv"
for p in $(projects_list); do
  f="$OUT/project_${p}_iam.json"
  [[ -s "$f" ]] || run_json "$f" gcloud projects get-iam-policy "$p" --format=json
  python3 - "$f" "$p" >>"$OUT/project_iam_bindings_dns.tsv" <<'PY' || true
import json,sys
path,proj=sys.argv[1],sys.argv[2]
try: d=json.load(open(path))
except Exception: sys.exit(0)
for b in d.get("bindings",[]):
    role=b.get("role","")
    if role.startswith("roles/dns") or role in ("roles/editor","roles/owner","roles/resourcemanager.projectIamAdmin"):
        for m in b.get("members",[]):
            print(f"{proj}\t{role}\t{m}")
PY
done

log "IAM/orgpol listo en $OUT (resumen DNS en project_iam_bindings_dns.tsv)"
