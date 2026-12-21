#!/usr/bin/env bash
# 07_resolution_tests.sh — Pruebas de resolucion DESDE un punto pivot
# (VM en GCP por region, o equipo/host on-premise por pais/oficina).
# Objetivo: medir latencia y ver POR DONDE se va cada consulta: resolver usado,
# banderas AD/CD, y si responde local o da la vuelta por otro pais/region
# (sintoma tipico de SD-WAN centralizado en una sola region).
#
# Parametrizacion: variables DOMAINS / DNS_SERVERS / IPS_A / TRACE en config.env
# (unico lugar). Si el pivot no tiene config.env, se aceptan por entorno:
#   DOMAINS="example.com private.googleapis.com" DNS_SERVERS="169.254.169.254 8.8.8.8" ./07_resolution_tests.sh
#   TRACE=1 ./07_resolution_tests.sh        # dig +trace (delegacion completa, mas lento)
#   IPS_A="203.0.113.10" ./07_resolution_tests.sh   # ademas PTR inversos de esas IPs
set -uo pipefail

# Carga config.env si esta junto a este script (../config.env), sin pisar entorno explicito.
_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
for _cfg in "${_SCRIPT_DIR}/../config.env" "${_SCRIPT_DIR}/config.env"; do
  if [[ -f "$_cfg" ]]; then
    # Solo tomar defaults de config si la variable no viene del entorno.
    _DOMAINS_ENV="${DOMAINS:-}"; _DNS_ENV="${DNS_SERVERS:-}"; _IPS_ENV="${IPS_A:-}"; _TRACE_ENV="${TRACE:-}"
    set -a; # shellcheck disable=SC1090
    source "$_cfg"; set +a
    [[ -n "$_DOMAINS_ENV" ]] && DOMAINS="$_DOMAINS_ENV"
    [[ -n "$_DNS_ENV" ]] && DNS_SERVERS="$_DNS_ENV"
    [[ -n "$_IPS_ENV" ]] && IPS_A="$_IPS_ENV"
    [[ -n "$_TRACE_ENV" ]] && TRACE="$_TRACE_ENV"
    break
  fi
done

OUT_FILE="${OUT_FILE:-$PWD/resolution-tests_$(hostname -s)_$(date +%Y%m%d_%H%M%S).tsv}"
DOMAINS="${DOMAINS:-example.com example.org private.googleapis.com storage.googleapis.com}"
DNS_SERVERS="${DNS_SERVERS:-}"   # vacio = solo resolver por defecto del pivot
IPS_A="${IPS_A:-}"
TRACE="${TRACE:-0}"

command -v dig >/dev/null || { echo "ERROR: instala bind-utils/dnsutils (dig) en el pivot" >&2; exit 1; }

{
  echo "# host=$(hostname -s) user=$(whoami) fecha=$(date -Iseconds 2>/dev/null || date)"
  echo "# resolv.conf:"; grep -E '^(nameserver|search|options)' /etc/resolv.conf 2>/dev/null || ipconfig /all 2>/dev/null | grep -i dns || true
  echo -e "server\tdomain\ttipo\tquery_time_ms\tstatus\tanswer\tflags"
} >"$OUT_FILE"

measure() {
  local server="$1" domain="$2" type="$3"
  local args=(+time=3 +tries=1 "$type")
  [[ -n "$server" ]] && args=("@$server" "${args[@]}")
  [[ "$TRACE" == "1" ]] && args=("${args[@]}" +trace)
  local out qt status ans flags
  out="$(dig "${args[@]}" "$domain" 2>&1)"
  qt="$(echo "$out" | awk '/Query time:/{print $4}')"
  status="$(echo "$out" | awk '/status:/{print $6}' | tr -d ',')"
  flags="$(echo "$out" | awk '/flags:/{print $3}' | tr -d ';')"
  # Primera respuesta A/AAAA/CNAME/PTR (ANSWER SECTION)
  ans="$(echo "$out" | awk '/ANSWER SECTION/{getline; print $1" -> "$5; exit}')"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "${server:-default}" "$domain" "$type" "${qt:-timeout}" "${status:-NO_REPLY}" "${ans:--}" "${flags:--}" >>"$OUT_FILE"
}

measure_ptr() {
  local server="$1" ip="$2"
  local args=(-x "$ip" +time=3 +tries=1)
  [[ -n "$server" ]] && args=("@$server" "${args[@]}")
  local out qt status ans flags
  out="$(dig "${args[@]}" 2>&1)"
  qt="$(echo "$out" | awk '/Query time:/{print $4}')"
  status="$(echo "$out" | awk '/status:/{print $6}' | tr -d ',')"
  flags="$(echo "$out" | awk '/flags:/{print $3}' | tr -d ';')"
  ans="$(echo "$out" | awk '/ANSWER SECTION/{getline; print $1" -> "$5; exit}')"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "${server:-default}" "$ip" "PTR" "${qt:-timeout}" "${status:-NO_REPLY}" "${ans:--}" "${flags:--}" >>"$OUT_FILE"
}

SERVERS=($DNS_SERVERS)
(( ${#SERVERS[@]} )) || SERVERS=("")
for s in "${SERVERS[@]}"; do
  for d in $DOMAINS; do
    measure "$s" "$d" "A"
    measure "$s" "$d" "AAAA"
  done
  for ip in $IPS_A; do
    measure_ptr "$s" "$ip"
  done
done

echo "Resultados: $OUT_FILE"
column -t "$OUT_FILE" 2>/dev/null || cat "$OUT_FILE"
