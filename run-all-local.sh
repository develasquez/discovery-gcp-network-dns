#!/usr/bin/env bash
# run-all-local.sh — Variante SIN bucket para clientes sin permisos de Storage.
#
# Uso:
#   ./run-all-local.sh
#
# Igual que run-all.sh (fases 00..06 + resumen, todo en local), pero fuerza
# ASSET_EXPORT_MODE=local: el snapshot de Asset Inventory se guarda como
# archivo en <OUTPUT_DIR>/assets/export_snapshot_local.json en vez de exigir
# un bucket GCS (`gcloud asset export` solo escribe a GCS/BigQuery).
# No requiere crear buckets ni permisos storage.*: solo lectura.
# El ASSET_EXPORT_BUCKET de config.env se ignora en este modo.
# Los archivos quedan en discovery-outputs/<ts>/ para tomarlos de ahi
# (tar/scp); al final se imprime el comando tar sugerido.
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export ASSET_EXPORT_MODE="local"
exec bash "$ROOT_DIR/run-all.sh" "$@"
