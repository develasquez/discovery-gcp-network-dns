# Cuestionario de discovery — DNS y networking en GCP

> Completar junto al barrido API (`run-all.sh`): las APIs responden *qué existe*; estas
> preguntas responden *por qué, quién es dueño y qué se puede cambiar*. Cada bloque indica
> qué decisión habilita. Reemplazar `<dominio-corporativo>` por el dominio real en uso.

## A. Organización GCP y gobernanza
1. ¿Cómo se agrupan folders y proyectos (por país, ambiente DEV/QA/PRD/DR, aplicación)? ¿Cuántos proyectos existen?
2. ¿Existe un proyecto de networking/hub por ambiente o por Shared VPC? ¿Cuál es el proyecto host de cada Shared VPC?
3. ¿Quién puede crear zonas Cloud DNS hoy (roles `roles/dns.admin`, Editor, Owner, service accounts) y quién lo aprobó?
4. ¿Existen org policies o deny policies que impidan crear zonas/redes fuera del proyecto hub? Sin esto, cualquier proyecto puede duplicar zonas en el Día 2.
5. ¿Hay inventarios previos (Asset Inventory export, Terraform state, CMDB) para cruzar contra el barrido? ¿Qué tan confiables son?

**Habilita:** diseño del hub centralizado de DNS y modelo de gobierno (IAM/org policy/Terraform).

## B. Ambientes y geografía
6. Lista de países/regiones con presencia GCP y on-premise, y cantidad de sitios (oficinas, plantas, estaciones) por país.
7. ¿Qué aplicaciones corren por país/ambiente (POS, TMS/logística, ERP, portales, GKE) y cuáles son críticas por ventana horaria?
8. ¿Qué regiones GCP se usan por ambiente? ¿La región de DR está activa, en cold standby o solo con respaldos? ¿Las zonas DNS están sincronizadas en DR?
9. ¿Ventanas de cambio nocturnas por sitio y períodos de freeze (cierre de año, campañas, fiestas locales)?

**Habilita:** cobertura de pivots por país/región y plan de trabajo realista.

## C. Red, SD-WAN y firewalls perimetrales
10. ¿Qué solución SD-WAN/firewall perimetral hay realmente por país (fabricante, modelo, topología hub-and-spoke o full mesh)? No asumir material previo sin validar.
11. ¿Todo el tráfico de sitios aterriza en un hub central (¿una sola región/país?) antes de resolver DNS en GCP, o hay breakout local a Internet por sitio?
12. ¿Las consultas DNS desde VPCs pasan hoy por firewalls (inspección UDP/53)? ¿Se observan saturación de sesiones o latencia atribuible?
13. Detalle de conectividad GCP: Dedicated/Partner Interconnect, HA VPN, Cloud Routers BGP (ASN, rangos anunciados — verificar `35.199.192.0/19` para forwarding saliente).
14. VPC Flow Logs: ¿activos en alguna subred? ¿Costo y retención? Valorar complementar con Cloud DNS Logging en vez de flow logs permanentes.

**Habilita:** diagnóstico de latencia real (ruta larga vs. servicio DNS lento) y recomendación de resolución regional vs. central.

## D. DNS on-premise, Active Directory e identidad
15. ¿Dónde resuelve hoy el DNS on-premise y cuál es la postura: se queda on-premise, o parte migra a Cloud DNS?
16. ¿Existen servidores DNS/AD **dentro de GCP**? ¿Cuántos, en qué proyectos/regiones, qué zonas/registros alojan, desde cuándo, quién los opera?
17. ¿La autenticación de usuarios/workloads es contra Entra ID/directorio en la nube o contra AD on-premise/Kerberos/LDAP? ¿Por país?
18. Por sitio: ¿hay controlador de dominio/DNS local? ¿Conditional forwarders, stub zones, scavenging, TTLs típicos?
19. ¿Qué aplicaciones dependen duramente de DNS (nombres en configs, SPNs, certificados por hostname, jobs de integración)?
20. ¿Qué VPCs/subredes resuelven hoy contra los servidores DNS legacy (reglas DHCP, `/etc/resolv.conf`, imágenes)?

**Habilita:** alcance real de una eventual migración AD→Cloud DNS y mapa de impacto por aplicación.

## E. Cloud DNS actual
21. ¿Qué zonas privadas/públicas existen y en qué proyectos? ¿Hay `dnsName` duplicados entre proyectos (split-brain)?
22. ¿Cómo resuelven las VPCs entre sí hoy: DNS peering zones (raíz `.`), server policies inbound, forwarding zones a on-premise, o DNS por proyecto?
23. Forwarding saliente a on-premise: ¿qué name servers y dominios, por qué conectividad, se anuncian las rutas de retorno al rango origen?
24. ¿Inbound server policy desde sitios/on-premise hacia GCP? ¿En qué subredes/regiones?
25. Zonas públicas: ¿DNSSEC activo, routing policies y failover probados, quién las opera (GCP vs registrar/edge externo)?
26. ¿Cloud DNS Logging habilitado en alguna zona? ¿Retención y envío a SIEM? ¿Response Policies (RPZ) en uso?
27. **DNS Armor:** ¿habilitado en alguna server policy/proyecto? ¿Qué categorías de amenazas (C2, tunneling, dominios recién creados) se buscan bloquear?
28. Volumetría y limpieza: registros por zona, huérfanos, `A` a IPs privadas sin uso, zonas inversas RFC1918.

**Habilita:** diseño target hub-and-spoke, recreación de zonas y activación segura de DNS Armor.

## F. Kubernetes / GKE
29. ¿Cuántos clústeres GKE, en qué proyectos/regiones, y usan kube-dns/CoreDNS o Cloud DNS for GKE? ¿NodeLocal DNSCache?
30. ¿Los pods resuelven servicios externos/on-premise vía el DNS del clúster? ¿Hay servicios internos expuestos sin nombre DNS gobernado?
31. Si se evalúa Cloud DNS for GKE: considerar que el reemplazo de kube-dns exige la zona en el **proyecto host de la Shared VPC** del clúster.

**Habilita:** dimensionar el capítulo GKE sin prometer lo que la topología no permite.

## G. Exposición pública: edge, balanceadores y Cloud Armor
32. Inventario de balanceadores externos por tipo (ALB global, NLB TCP/SSL proxy, passthrough, interno, PSC) y dominios que apuntan a cada uno.
33. Edge externo (ej. Cloudflare u otro): ¿actúa solo como DNS autoritativo o también como proxy/WAF? ¿Qué dominios/zones están ahí y cuáles no pueden estar?
34. ¿Existe **mTLS/certificados cruzados** entre el edge externo y el balanceador GCP? Sin esto, el tráfico puede entrar directo por IP al balanceador saltando el edge.
35. ¿Cloud Armor está aplicado por backend service? ¿Se evaluó una política jerárquica (organización/folder/proyecto) centralizada?
36. Certificados SSL por balanceador: emisor, renovación, expiraciones próximas, certificados self-managed críticos.
37. Health checks y failover regional de ALB globales: ¿probados o manuales?

**Habilita:** priorizar superficie expuesta y controles por balanceador crítico.

## H. Seguridad y observabilidad DNS
38. ¿Qué controles anti-C2/tunneling DNS existen hoy (firewall perimetral, Infoblox u otro, DNS Armor)? ¿Se duplican o complementan?
39. ¿Quién consume los logs DNS (SIEM/SOC)? ¿Alertas por volumen, dominios nuevos, NXDOMAIN anómalos, tunneling?
40. Egress DNS: ¿los workloads pueden resolver directo a Internet o están forzados al resolver corporativo?
41. Requisitos de cumplimiento/auditoría para retención de logs de resolución, por país.

## I. Operación y cambios
42. Proceso para crear/modificar un registro: quién aprueba, en qué sistema, cuánto tarda, ¿queda ticket/despliegue versionado?
43. Dueño de cada zona/aplicación crítica: ¿quién responde si un registro cambia?
44. ¿Ensayos en DEV/QA antes de PRD y ventanas de rollback probadas?
45. Contactos por sitio/país para pivots y permisos para ejecutar `07_resolution_tests.sh`.

## J. Terraform / IaC y gobierno Día 2
46. ¿Qué adopción real de Terraform existe (repositorios, pipelines, state remoto) y en qué proyectos?
47. ¿Se acepta un esquema donde un repositorio de zonas es la **única fuente de verdad** y solo el pipeline puede crearlas (ningún humano toca Cloud DNS directo)? ¿Quiénes acceden al repo?
48. ¿Se aceptan deny policies/IAM restrictivo para bloquear la creación de zonas fuera del pipeline?

## K. Alcance y criterios de cierre
49. ¿Assessment de levantamiento primero y proyecto de implementación después, en dos aprobaciones? ¿Qué evidencia mínima se espera del assessment?
50. ¿IPAM está dentro o fuera de alcance? DNS Armor/Cloud DNS **no** incluye IPAM: si se requiere, tratarlo como iniciativa separada.
51. ¿Migración de zonas legacy (AD/Zones en VMs) como capítulo opcional cotizado tras el levantamiento?
52. Entregables esperados: inventario certificado, mapa de resolución por sitio/región, gaps priorizados (DNS Armor, Cloud Armor/mTLS, zonas duplicadas/huérfanas, servidores legacy a retirar) y roadmap por oleadas. ¿Falta algo?
53. Ventanas de fondos/programas de fondeo aplicables, fechas límite de aprobación y presupuesto disponible por fase.

---
### Mínimos antes de estimar
- [ ] `config.env` completo y `./run-all.sh` ejecutado con cuenta read-only
- [ ] Pivot tests en ≥1 punto por sitio/país representativo + 1 VM GCE por región usada
- [ ] Respuestas de C10 (SD-WAN real) y D15–D17 (AD/Entra/VMs DNS)
- [ ] Confirmación del proyecto hub / hosts de Shared VPC y del modelo Terraform deseado
