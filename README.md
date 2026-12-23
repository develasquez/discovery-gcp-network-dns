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

## Variante sin bucket (local) — clientes sin permisos de Storage

Si el cliente **no puede crear buckets ni escribir en GCS**, correr la variante local:

```bash
./run-all-local.sh
```

Es el mismo barrido (fases 00–06 + resumen), forzando `ASSET_EXPORT_MODE=local`:
el snapshot completo de Asset Inventory se guarda como archivo
`assets/export_snapshot_local.json` dentro de la carpeta de salida local
(`discovery-outputs/<ts>/`) en vez de exportarse a un bucket. Esto es así porque
`gcloud asset export` solo escribe a GCS/BigQuery, no a disco; el equivalente
local se obtiene con `search-all-resources` (lectura pura).

- **Sin permisos nuevos:** no requiere `storage.buckets.create` ni `storage.objects.create`;
  solo los permisos read-only listados en *Prerrequisitos*. El resto de los colectores
  ya escribía todo en local — el bucket solo se usaba para este snapshot opcional.
- **Tomar los archivos de ahí:** al terminar, `run-all.sh` imprime el comando `tar`
  sugerido para empaquetar `discovery-outputs/<ts>/` y llevarlo por `scp`/canal acordado.
- Equivalente manual: dejar `ASSET_EXPORT_MODE="local"` en `config.env` y correr `./run-all.sh`.
  En modo `local` se ignora cualquier `ASSET_EXPORT_BUCKET` de la configuración.
- Nota de volumen: el snapshot local completo puede ser un archivo grande en orgs
  numerosas; los `search-*.json` por bloque (red, DNS, LB, …) ya cubren el análisis
  sin él — con `ASSET_EXPORT_MODE="none"` se omite.

## Parámetros — un solo lugar: `config.env`

| Variable | Default | Descripción |
| :--- | :--- | :--- |
| `ORG_ID` | *(obligatorio)* | Organización GCP (número o `organizations/<id>`) |
| `OUTPUT_MODE` | `timestamp` | `timestamp` = `discovery-outputs/<ts>/`; `fixed` = usa `OUTPUT_DIR` |
| `OUTPUT_BASE_DIR` | `<raíz>/discovery-outputs` | Carpeta base de salidas |
| `OUTPUT_DIR` | — | Solo con `OUTPUT_MODE=fixed` |
| `PROJECTS_FILE` | *(auto)* | Lista de proyectos a barrer; vacío = genera `projects.txt` con los accesibles |
| `SKIP_PROJECT_PATTERNS` | `sys- gen-lang-client` | Proyectos a saltar en todo el barrido (espacios; término sin `*` = prefijo o sufijo del ID, con `*` = glob). Los saltados quedan en `errors/skipped.log` |
| `ASSET_EXPORT_MODE` | `auto` | Modo del snapshot de Asset Inventory: `auto` (bucket→`gcs`, sin bucket→`none`), `local` (archivo en disco, sin bucket), `gcs`, `none` |
| `ASSET_EXPORT_BUCKET` | *(vacío)* | Bucket GCS para el snapshot, solo con `ASSET_EXPORT_MODE=gcs` (o `auto` con bucket) |
| `ASSET_EXPORT_PREFIX` | `gcp-network-dns-discovery` | Prefijo en el bucket de export (solo modo `gcs`) |
| `MAX_RECORDS_PER_ZONE` | `10000` | Tope de record sets exportados por zona DNS |
| `SKIP_NEG` | `0` | `1` omite Network Endpoint Groups (una consulta agregada por proyecto) |
| `GCLOUD_MIN_INTERVAL_SECONDS` | `0.5` | Pausa entre llamadas `gcloud`; `0.5` limita el arranque a unas 2 llamadas por segundo |
| `GCLOUD_MAX_RETRIES` | `3` | Reintentos adicionales ante cuota 429, timeout o error transitorio 5xx |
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

Las fases de red, balanceadores, instancias y GKE usan listados agregados por proyecto
en vez de repetir llamadas para cada región/zona. Las llamadas se mantienen secuenciales;
el intervalo configura el ritmo entre comandos y cada comando puede paginar internamente.
Ante 429/cuota se espera con backoff exponencial y jitter; los errores de permisos y sintaxis
se registran sin reintento.

Cada collector guarda JSON por proyecto en subcarpetas, nunca aborta por un proyecto con
permiso denegado (errores en `errors/errors.log`: son parte del entregable) y **no muta nada**.
Los resultados vacíos **no generan archivo** (ningún JSON con contenido `[]`): sin recursos
no hay evidencia que guardar; los fallos dejan solo su `.err`.

Los proyectos donde una API simplemente **no está habilitada** se saltan sin error
(`errors/skipped.log`): API apagada = servicio no en uso, no un fallo ni un pedido de
habilitación. El barrido nunca se detiene esperando habilitar APIs (prompts de `gcloud`
desactivados y stdin cerrado en todos los colectores). Igual se saltan los proyectos
que coincidan con `SKIP_PROJECT_PATTERNS` (por defecto `sys-` y `gen-lang-client-*`,
autogestionados de Google), que no se consideran en ninguna fase.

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

- `recomendaciones.md` — patrones y riesgos habituales que el levantamiento debe confirmar o descartar.

## Seguridad y manejo de salidas

Las salidas contienen metadata sensible (IPs, records, IAM, nombres de proyectos). Están
gitignored (`discovery-outputs/`, `outputs/`): compartirlas solo por el canal acordado con la
organización y no versionarlas en el repositorio.
