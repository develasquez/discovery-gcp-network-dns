# Recomendaciones y riesgos habituales — qué debe confirmar el levantamiento

> Guía genérica de patrones observados en entornos GCP híbridos multi-proyecto/multi-país.
> Ninguna afirmación de esta lista se da por cierta: cada punto se confirma o se descarta
> con la salida de `run-all.sh` y el cuestionario (`cuestionario-discovery.md`).

## 1. Tesis de trabajo
- Muchos incidentes atribuidos a "DNS" son en realidad de **red** (rutas largas, hairpinning por un
  único hub) o de **gobernanza** (zonas duplicadas, permisos excesivos para crear zonas).
- Por eso el orden correcto es: **levantar con evidencia de API → diseñar → recién ahí estimar**
  la implementación. Comprometer remediación sin inventario produce alcances imprecisos.
- El esfuerzo del levantamiento se contabiliza dentro del proyecto total posterior.

## 2. Zonas DNS regadas y duplicadas
- Síntoma frecuente: cada proyecto crea su zona privada (`<proyecto>.internal.<dominio>`)
  y nadie gobierna el árbol de nombres. Resultado: duplicados entre proyectos, registros
  huérfanos y resolución dependiente del proyecto donde corre el workload.
- Patrón recomendado: zonas privadas centralizadas en el proyecto de networking/hub;
  el resto de VPCs resuelve vía DNS peering (raíz `.`) o forwarding hacia el hub.
- Verificar con: `duplicate_zones.csv` + describe de zonas (networks vinculadas por zona).

## 3. Gobierno Día 2 (el problema aparece después de migrar)
- Sin guardrails, cualquier equipo vuelve a crear zonas fuera del hub. Controles complementarios:
  IAM mínimo para `dns.*` (solo roles/pipeline de plataforma), deny policies y, cuando aplique,
  políticas organizacionales que restrinjan la creación de recursos de red/DNS.
- **Terraform como fuente única de verdad**: repositorio versionado de zonas y records; solo el
  pipeline de CI/CD tiene permiso de crearlos. Un humano nunca edita Cloud DNS directo.
  Revisar antes la adopción real de Terraform (pregunta J del cuestionario).

## 4. DNS Armor y políticas de protección saliente
- DNS Armor (protective DNS sobre server policies) suele ser una habilitación acotada:
  elegir categorías (C2, tunneling DNS, dominios recién creados/DGA) y medir falsos positivos.
- Es complementario, no reemplazo, del filtrado perimetral existente: inventariar controles
  actuales antes de duplicar licencias/telemetría.
- Verificar con: describe de `dns policies` (script 04) — campos de seguridad/protective por policy.

## 5. Latencia de resolución en sitios remotos
- Si todos los sitios resuelven contra un único hub lejano, la latencia percibida es de red,
  no del servicio DNS. Evaluar resolución regional por sitio/región cuando la topología lo permita.
- Evidencia necesaria: pivot tests (script 07) con `query_time_ms`, resolver efectivo y
  `dig +trace`, en al menos un host por sitio representativo y una VM por región GCP usada.
- VPC Flow Logs permanentes pueden ser caros: para visibilidad DNS preferir Cloud DNS Logging
  acotado por zona/proyecto, con retención definida hacia el SIEM.

## 6. Servidores DNS legacy dentro de GCP
- VMs Windows actuando como DNS/AD dentro de GCP son punto único de falla, deuda de parches y
  costo evitable — pero su retiro exige inventario de registros y dependencias (aplicaciones que
  apuntan a esas IPs, SPNs, forwarders condicionales).
- El DNS **on-premise** puede quedarse on-premise: no confundir "eliminar el resolver legacy en la
  nube" con "migrar todo el DNS corporativo". Son decisiones separadas (ver preguntas D15–D20).
- Candidatas detectadas por el script 06 (imagen Windows, tags/nombres `dns|ad|dc`, IP pública):
  validar una por una con los dueños antes de incluirlas en alcance.

## 7. Exposición pública: edge externo, balanceadores y Cloud Armor
- Si un edge/WAF externo (ej. Cloudflare) se usa solo como DNS, el balanceador GCP sigue alcanzable
  directo por IP: el atacante no necesita pasar por el edge. Defensas en capas:
  1. **mTLS/certificados cruzados** edge↔balanceador (el balanceador solo acepta tráfico del edge).
  2. **Cloud Armor** por backend service, o **políticas jerárquicas** (organización/folder/proyecto)
     para no repetir reglas balanceador por balanceador.
- Dominios que **no pueden** estar detrás del edge externo quedan prioritarios en el gap analysis.
- Verificar con: script 05 (`lb_gaps.csv`: backends sin `securityPolicy`, certificados por vencer).

## 8. DNS en Kubernetes (GKE)
- kube-dns/CoreDNS por clúster consume recursos y deja la resolución interna fuera del gobierno
  central de DNS. Cloud DNS for GKE lo reemplaza por resolución administrada (SLA del servicio).
- Limitante: el reemplazo directo solo aplica si la zona/proyecto de DNS coincide con el
  **proyecto host de la Shared VPC** donde nace el clúster. Fuera de ese caso, es un capítulo aparte.
- Tratarlo como mejora posterior (*nice to have*), no como requisito del núcleo DNS/red.

## 9. IPAM no es DNS Armor ni Cloud DNS
- La gestión de direccionamiento IP (IPAM: reservas, estudios de utilización, asignación por sitio)
  es una capacidad distinta. Si aparece como requerimiento, declararla fuera de alcance del
  proyecto DNS y tratarla como iniciativa separada con su propio levantamiento.

## 10. Qué levantar además de DNS y balanceadores
1. Asset Inventory completo de red (script 01): VPCs, subredes, peerings, routers BGP, VPN/Interconnect.
2. IAM efectivo sobre DNS (script 02): quién *puede* crear zonas hoy, incluidos Editor/Owner heredados.
3. Org policies y deny policies vigentes sobre redes/DNS.
4. Mapa de resolución real por sitio/región (script 07 + `dig +trace`): sin esto, la latencia es opinión.
5. Superficie expuesta: IPs públicas (forwarding rules), backends sin Cloud Armor, certificados por vencer.
6. Zonas duplicadas y huérfanas; zonas privadas sin networks vinculadas.
7. Adopción real de Terraform/IaC y permisos de las service accounts de despliegue sobre DNS.

## 11. Entregables recomendados del assessment
1. Inventario certificado por proyecto: zonas y records, balanceadores por tipo, red/VPC, GKE, VMs legacy.
2. Mapa de resolución end-to-end (workloads↔hub↔on-premise↔sitios) con latencias medidas en pivots.
3. Matriz de gaps priorizada: DNS Armor, Cloud Armor/mTLS, zonas duplicadas/huérfanas, servidores DNS a retirar.
4. Diseño target: hub DNS centralizado + gobierno (IAM/org policy/Terraform) + oleadas de migración.
5. Estimación cerrada de la implementación, con capítulos opcionales explícitos (migración de zonas legacy, GKE).
