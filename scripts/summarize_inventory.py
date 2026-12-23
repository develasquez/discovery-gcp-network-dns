#!/usr/bin/env python3
"""summarize_inventory.py — resume la salida de los collectors 00-06.

Uso:  python3 summarize_inventory.py <OUTPUT_DIR>
Genera: <OUTPUT_DIR>/summary.md, inventory.csv, duplicate_zones.csv, lb_gaps.csv

Solo biblioteca estandar. Tolerante a archivos faltantes/vacios (permisos denegados
en proyectos puntuales): lo que no se pudo recolectar se reporta, no se inventa.

Heuristicas (marcar en la propuesta como INFERIDO, validar en sesion):
- Tipo de LB inferido desde forwarding-rules[*].target + alcance del archivo.
- Backend sin Cloud Armor = backendService sin campo securityPolicy.
- VM Windows DNS candidata = imagen/licencia windows|sqlserver o tag/nombre ~dns|domain|ad.
- Zona duplicada = mismo dnsName en >1 proyecto (riesgo governance/split-brain).
"""
import csv
import glob
import json
import os
import re
import sys
from collections import Counter, defaultdict
from datetime import datetime, timezone

OUT = sys.argv[1] if len(sys.argv) > 1 else "."
MAX_ROWS = 250


def load(path):
    try:
        with open(path, encoding="utf-8", errors="ignore") as fh:
            txt = fh.read().strip()
        return json.loads(txt) if txt else None
    except Exception:
        return None


def as_list(obj):
    if obj is None:
        return []
    if isinstance(obj, list):
        return obj
    if isinstance(obj, dict):
        for k in ("items", "resources", "results", "clusters", "managedZones", "zones"):
            if isinstance(obj.get(k), list):
                return obj[k]
        return [obj]
    return []


def proj_of(path, item_name=""):
    base = os.path.basename(path)
    return base.split("__")[0] if "__" in base else ""


def main():
    lines = []
    inv_rows = []
    lines.append("# Discovery GCP Network/DNS — Resumen automatico")
    lines.append(f"- Generado: {datetime.now(timezone.utc).isoformat()}")
    lines.append(f"- Carpeta analizada: `{OUT}`")
    lines.append("- Heuristicas marcadas como INFERIDO: validar siempre en sesion con la organizacion.")
    lines.append("")

    # ---------- Proyectos / API DNS ----------
    projects = []
    pfile = os.path.join(OUT, "projects.txt")
    if os.path.exists(pfile):
        projects = [l.strip() for l in open(pfile) if l.strip() and not l.startswith("#")]
    svc_dns = []
    svc_path = os.path.join(OUT, "org", "services_enabled.tsv")
    if os.path.exists(svc_path):
        cur = None
        for raw in open(svc_path):
            raw = raw.rstrip("\n")
            if raw.startswith("== "):
                cur = raw[3:].strip()
            elif "dns.googleapis.com" in raw and cur:
                svc_dns.append(cur)
    lines.append("## 1. Proyectos")
    lines.append(f"- Proyectos barridos (projects.txt): **{len(projects)}**")
    lines.append(f"- Con `dns.googleapis.com` habilitada: **{len(set(svc_dns))}** "
                 f"(ojo: proyectos con API DNS habilitada != proyectos con zonas)")
    lines.append("")

    # ---------- Cloud DNS ----------
    zones_by_name = defaultdict(list)   # dnsName -> [(project, zone, kind)]
    zone_counts = Counter()
    dns_like = Counter()
    for path in sorted(glob.glob(os.path.join(OUT, "dns", "*__zone_*_describe.json"))):
        d = load(path)
        if not isinstance(d, dict):
            continue
        proj = proj_of(path)
        zname = d.get("name", "?")
        dns_name = (d.get("dnsName") or "").rstrip(".")
        if d.get("forwardingConfig"):
            kind = "forwarding->on-prem"
        elif d.get("peeringConfig"):
            kind = "peering"
        elif d.get("privateVisibilityConfig"):
            kind = "private"
        else:
            kind = "public"
        zone_counts[kind] += 1
        zones_by_name[dns_name].append((proj, zname, kind))
        dnssec = (d.get("dnssecConfig") or {}).get("state", "-")
        logging = "ON" if (d.get("loggingConfig") or {}).get("enableLogging") else "OFF"
        inv_rows.append(["dns_zone", proj, zname,
                         f"dnsName={dns_name} kind={kind} dnssec={dnssec} logging={logging} "
                         f"records={d.get('recordSetCount','?')}"])
        dns_like[(proj, kind)] += 1
    dup = {k: v for k, v in zones_by_name.items() if len(v) > 1 and k}
    lines.append("## 2. Cloud DNS — zonas")
    lines.append(f"- Total zonas (describe): **{sum(zone_counts.values())}**  " +
                 ", ".join(f"{k}={v}" for k, v in sorted(zone_counts.items())))
    lines.append(f"- Zonas duplicadas (mismo dnsName en >1 proyecto): **{len(dup)}**")
    for dns_name, entries in list(dup.items())[:MAX_ROWS]:
        lines.append(f"  - `{dns_name}`: " + ", ".join(f"{p}/{z}({k})" for p, z, k in entries))
    if dup:
        with open(os.path.join(OUT, "duplicate_zones.csv"), "w", newline="") as fh:
            w = csv.writer(fh); w.writerow(["dnsName", "projects_zones"])
            for k, v in dup.items():
                w.writerow([k, "; ".join(f"{p}/{z}({kind})" for p, z, kind in v)])
    lines.append("")

    # ---------- Load balancers ----------
    lb_counter = Counter()
    lb_gaps = []
    exp_counter = Counter()
    for path in sorted(glob.glob(os.path.join(OUT, "lbs", "*__forwarding_rules_*.json"))):
        proj = proj_of(path)
        for fr in as_list(load(path)):
            # Los nuevos archivos __all.json contienen recursos globales y regionales.
            scope = "global" if not fr.get("region") else "regional"
            target = fr.get("target", "") or ""
            name = fr.get("name", "?")
            ip = fr.get("IPAddress", "?")
            proto = fr.get("IPProtocol", "?")
            if "serviceAttachments" in target:
                kind = "PSC endpoint (no es LB)"
            elif "targetHttpsProxies" in target:
                kind = f"ALB HTTPS {'externo global' if scope=='global' else 'interno regional'}"
            elif "targetHttpProxies" in target:
                kind = f"ALB HTTP {'externo global' if scope=='global' else 'interno regional'}"
            elif "targetSslProxies" in target:
                kind = "NLB SSL Proxy (global)"
            elif "targetTcpProxies" in target:
                kind = "NLB TCP Proxy (global)"
            elif "targetPools" in target:
                kind = "Classic LB / passthrough por pool"
            elif fr.get("backendService"):
                kind = "Passthrough NLB regional (L4)"
            else:
                kind = "Forwarding rule (clasificar manual)"
            lb_counter[kind] += 1
            inv_rows.append(["forwarding_rule", proj, name, f"scope={scope} type={kind} ip={ip} proto={proto}"])
            if scope == "global" and "PSC" not in kind:
                exp_counter[proj] += 1
    for path in sorted(glob.glob(os.path.join(OUT, "lbs", "*__backend_services_*.json"))):
        proj = proj_of(path)
        for bs in as_list(load(path)):
            if not bs.get("securityPolicy"):
                lb_gaps.append((proj, bs.get("name", "?"), "backend sin securityPolicy (Cloud Armor)"))
            inv_rows.append(["backend_service", proj, bs.get("name", "?"),
                             f"protocol={bs.get('protocol')} armor={'YES' if bs.get('securityPolicy') else 'NO'}"])
    certs = []
    now = datetime.now(timezone.utc)
    for path in sorted(glob.glob(os.path.join(OUT, "lbs", "*__ssl_certificates.json"))):
        for c in as_list(load(path)):
            exp = (c.get("expireTime") or "")[:10]
            certs.append((proj_of(path), c.get("name", "?"), c.get("type", "?"), exp))
    lines.append("## 3. Load balancers (INFERIDO por target/alcance)")
    for k, v in lb_counter.most_common():
        lines.append(f"- {k}: **{v}**")
    lines.append(f"- IPs globales expuestas (forwarding global no-PSC): **{sum(exp_counter.values())}** "
                 "— superficie de bypass directo por IP si el edge/WAF no exige mTLS.")
    lines.append(f"- Backend services sin Cloud Armor: **{len(lb_gaps)}** (detalle en lb_gaps.csv)")
    if lb_gaps:
        with open(os.path.join(OUT, "lb_gaps.csv"), "w", newline="") as fh:
            w = csv.writer(fh); w.writerow(["project", "backend_service", "gap"])
            w.writerows(lb_gaps[:MAX_ROWS])
    if certs:
        lines.append(f"- Certificados SSL recolectados: **{len(certs)}** (revisar expireTime < 60 dias en inventory.csv)")
    lines.append("")

    # ---------- Instancias candidatas Windows DNS/AD ----------
    cands = []
    for path in sorted(glob.glob(os.path.join(OUT, "gke_instances", "*__instances_*.json"))):
        proj = proj_of(path)
        for inst in as_list(load(path)):
            blob = json.dumps(inst).lower()
            tags = ",".join(((inst.get("tags") or {}).get("items") or []))
            img = ""
            for dsk in inst.get("disks") or []:
                img += ((dsk.get("initializeParams") or {}).get("sourceImage") or "") + " "
                img += " ".join(dsk.get("licenses") or [])
            looks_win = "windows" in img.lower()
            looks_dns = bool(re.search(r"(^|[^a-z])(dns|ad|dc|domain)[^a-z]|dns|domain-controller", (inst.get("name","")+" "+tags).lower()))
            if looks_win or looks_dns:
                ext = ""
                for ni in inst.get("networkInterfaces") or []:
                    for ac in ni.get("accessConfigs") or []:
                        ext = ac.get("natIP", ext)
                cands.append((proj, inst.get("zone", "?").split("/")[-1], inst.get("name", "?"),
                              img.strip()[:60], tags, ext or "(sin IP publica)"))
    lines.append("## 4. VMs candidatas Windows/DNS/AD (INFERIDO)")
    lines.append(f"- Candidatas: **{len(cands)}**")
    for c in cands[:MAX_ROWS]:
        lines.append(f"  - `{c[0]}` {c[1]} `{c[2]}` img={c[3] or '-'} tags={c[4] or '-'} extIP={c[5]}")
    lines.append("")

    # ---------- GKE ----------
    clusters = 0
    for path in sorted(glob.glob(os.path.join(OUT, "gke_instances", "*__gke_clusters_*.json"))):
        clusters += len(as_list(load(path)))
    lines.append("## 5. GKE")
    lines.append(f"- Clusters (list agregado por proyecto): **{clusters}** — detalle DNS (kube-dns vs Cloud DNS) en los describe.")
    lines.append("")

    # ---------- Asset inventory counts ----------
    asset_counts = Counter()
    for path in sorted(glob.glob(os.path.join(OUT, "assets", "*.json"))):
        for a in as_list(load(path)):
            if isinstance(a, dict) and a.get("assetType"):
                asset_counts[a["assetType"]] += 1
    lines.append("## 6. Cloud Asset Inventory (conteo por tipo)")
    for t, n in asset_counts.most_common(60):
        lines.append(f"- `{t}`: {n}")
    lines.append("")

    with open(os.path.join(OUT, "inventory.csv"), "w", newline="") as fh:
        w = csv.writer(fh); w.writerow(["category", "project", "name", "detail"])
        w.writerows(inv_rows)
    with open(os.path.join(OUT, "summary.md"), "w") as fh:
        fh.write("\n".join(lines) + "\n")
    print("\n".join(lines))
    print(f"\nEscrito: {OUT}/summary.md, inventory.csv" +
          (", duplicate_zones.csv" if dup else "") +
          (", lb_gaps.csv" if lb_gaps else ""))


if __name__ == "__main__":
    main()
