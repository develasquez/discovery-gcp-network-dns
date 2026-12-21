# GCP Network & DNS Discovery

Kit **agnóstico y read-only** para levantar el estado real de la red y el DNS de una
organización en Google Cloud: Asset Inventory, proyectos e IAM, VPC/peering/VPN/Interconnect,
Cloud DNS (zonas, records, policies, DNS Armor), balanceadores de todos los tipos, GKE e
instancias candidatas a servidores DNS/AD legacy, más pruebas de resolución desde puntos pivot.

Sirve para producir evidencia de API antes de dimensionar una remediación: qué zonas existen y
dónde, qué balanceadores están expuestos, quién puede crear zonas DNS, y por dónde se va
realmente la resolución desde cada sitio/región.

## Inicio rápido (un solo comando)

```bash
cp config.env.example config.env   # completar ORG_ID y demás parámetros (único lugar)
./run-all.sh
```

No requiere instalar dependencias Python (solo biblioteca estándar) ni librerías de Google:
todo se recolecta con la CLI `gcloud` de una cuenta **read-only**.

## Parámetros — un solo lugar: `config.env`

| Variable | Default | Descripción |
| :--- | :--- | :--- |
| `ORG_ID` | *(obligatorio)* | Organización GCP (número o `organizations/<id>`) |
| `OUTPUT_MODE` | `timestamp` | `timestamp` = `discovery-outputs/<ts>/`; `fixed` = usa `OUTPUT_DIR` |
| `OUTPUT_BASE_DIR` | `<raíz>/discovery-outputs` | Carpeta base de salidas |
| `OUTPUT_DIR` | — | Solo con `OUTPUT_MODE=fixed` |
| `PROJECTS_FILE` | *(auto)* | Lista de proyectos a barrer; vacío = genera `projects.txt` con los accesibles |
| `ASSET_EXPORT_BUCKET` | *(vacío)* | Bucket GCS opcional para snapshot completo de Asset Inventory |
| `ASSET_EXPORT_PREFIX` | `gcp-network-dns-discovery` | Prefijo en el bucket de export |
| `MAX_RECORDS_PER_ZONE` | `10000` | Tope de record sets exportados por zona DNS |
| `SKIP_NEG` | `0` | `1` omite Network Endpoint Groups por zona (más rápido en orgs grandes) |
| `START_AT` | *(vacío)* | Ej. `04` para re-correr desde la fase DNS sin repetir todo |
| `DOMAINS` / `DNS_SERVERS` / `IPS_A` / `TRACE` | ver `config.env.example` | Pruebas pivot (script 07): dominios, servidores `@`, IPs para PTR, `dig +trace` |

`config.env` está en `.gitignore` (contiene el ID real de la organización). Versionar solo
`config.env.example`.

## Qué ejecuta `run-all.sh`

| Fase | Script | Levanta |
| :--- | :--- | :--- |
| 00 | `00_preflight.sh` | Cuenta, organización, folders, `projects.txt`, APIs habilitadas por proyecto |
| 01 | `01_assets_org.sh` | Cloud Asset Inventory (`search-all-resources`, read-mask completo) por bloques: red, DNS, LB, GKE/instancias, network security, jerarquía |
| 02 | `02_projects_iam_orgpol.sh` | IAM efectivo de DNS por proyecto, organization policies, deny policies, roles custom |
| 03 | `03_network.sh` | VPC, subredes, firewalls, rutas, describe de redes (peerings/Shared VPC/PSA), Cloud Routers BGP, HA VPN, Interconnect, PSC, NAT, direcciones |
| 04 | `04_dns.sh` | Cloud DNS: managed zones públicas/privadas/peering/forwarding (DNSSEC, logging), records por zona, server policies inbound/outbound (DNS Armor), response policies, quotas |
| 05 | `05_loadbalancers.sh` | Forwarding rules, backend services, URL maps, proxies HTTP/HTTPS/SSL/TCP, certificados SSL, health checks, Cloud Armor, NEGs |
| 06 | `06_gke_instances.sh` | Clústeres GKE (tipo de DNS del clúster) e instancias GCE (imágenes Windows, tags DNS/AD, IPs públicas, metadata) |
| — | `summarize_inventory.py` | `summary.md`, `inventory.csv`, `duplicate_zones.csv`, `lb_gaps.csv` |

Cada collector guarda JSON por proyecto en subcarpetas, nunca aborta por un proyecto con
permiso denegado (errores en `errors/errors.log`: son parte del entregable) y **no muta nada**.

## Prerrequisitos

- `gcloud` SDK y `python3`. En el host pivot además: `dig` (bind-utils/dnsutils).
- Cuenta read-only (usuario o service account impersonada) con al menos: Cloud Asset Viewer a
  nivel organización, Organization/Folder Viewer, Project Viewer, `iam.securityReviewer` (o
  `resourcemanager.projects.getIamPolicy`), Compute Viewer, DNS Viewer, Container Viewer.

## Pruebas pivot (script 07)

Copiar la carpeta (o solo el script) a cada punto de medición y correrlo ahí — la evidencia de
latencia/DNS **no se puede obtener desde una sola máquina**:

```bash
# En un host on-premise por sitio/oficina y en una VM GCE por región usada:
./scripts/07_resolution_tests.sh        # usa DOMAINS/DNS_SERVERS de config.env
TRACE=1 ./scripts/07_resolution_tests.sh
```

Salida TSV con `server, domain, tipo, query_time_ms, status, answer, flags` por consulta:
permite detectar resolutores forzados a otra región/país y comparar contra el diseño esperado.

## Interpretar la salida

- `org/services_enabled.tsv`: proyectos con `dns.googleapis.com` habilitada (comparar contra proyectos con zonas).
- `dns/<proyecto>__zone_<zona>_describe.json`: `privateVisibilityConfig` (VPCs y clústeres GKE vinculados),
  `forwardingConfig` (name servers on-premise), `peeringConfig`, `dnssecConfig`, `loggingConfig`, `recordSetCount`.
- `lbs/*forwarding_rules*`: el resumen los clasifica en ALB global/regional, NLB TCP/SSL/passthrough,
  Classic LB o endpoint PSC (inferencia por `target` del forwarding rule — validar en sesión).
- `lb_gaps.csv`: backend services sin `securityPolicy` (Cloud Armor) e IPs globales expuestas.
- `duplicate_zones.csv`: mismo `dnsName` en más de un proyecto (riesgo de split-brain/gobierno).

## Documentos complementarios

- `cuestionario-discovery.md` — preguntas para completar lo que las APIs no responden
  (topología SD-WAN real, AD/Entra ID, dueños de aplicaciones, ventanas, gobierno Día-2).
- `recomendaciones.md` — patrones y riesgos habituales que el levantamiento debe confirmar o descartar.

## Seguridad y manejo de salidas

Las salidas contienen metadata sensible (IPs, records, IAM, nombres de proyectos). Están
gitignored (`discovery-outputs/`, `outputs/`): compartirlas solo por el canal acordado con la
organización y no versionarlas en el repositorio.
