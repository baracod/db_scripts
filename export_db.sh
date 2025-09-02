#!/usr/bin/env bash
set -euo pipefail

# ──────────────────────────────────────────────────────────────
# export_db.sh — Export MariaDB/MySQL databases
# - Mode CLI: arguments (--all / bases / options)
# - Mode interactif: si aucun argument
# ──────────────────────────────────────────────────────────────

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

EXPORT_DIR="$SCRIPT_DIR/exports"
mkdir -p "$EXPORT_DIR"

# Charger .env
if [[ -f .env ]]; then
  set -a
  grep -E '^[A-Za-z_][A-Za-z0-9_]*=' .env >/tmp/bd_env.$$ || true
  # shellcheck disable=SC1090
  source /tmp/bd_env.$$
  rm -f /tmp/bd_env.$$
  set +a
else
  echo "ERREUR: fichier .env introuvable dans $(pwd)" >&2
  exit 1
fi

: "${DB_HOST:=127.0.0.1}"
: "${DB_PORT:=3306}"
: "${DB_USER:=root}"
: "${DB_PASSWORD:=}"
: "${DUMP_OPTIONS:=--single-transaction --routines --triggers --events --hex-blob}"
: "${IGNORE_DATABASES:=mysql information_schema performance_schema sys}"

usage() {
  cat <<'USAGE'
Usage:
  ./export_db.sh --all [--pc NOM] [-zip|-gz]
  ./export_db.sh db1 [db2 ...] [--pc NOM] [-zip|-gz]

Si aucun argument n'est fourni :
  - Affiche la liste des bases
  - L'utilisateur choisit une base
  - Demande si compresser (gz / zip / none)

Options:
  --all        Exporter toutes les bases (hors systèmes)
  --pc NOM     Nom du PC dans le nom de fichier (défaut: hostname)
  -zip         Compresser en .zip
  -gz          Compresser en .gz
  -h|--help    Afficher l'aide
USAGE
}

ALL=false
COMPRESS="none"
PC_NAME="$(hostname)"
ARGS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --all) ALL=true; shift ;;
    --pc)  PC_NAME="${2:?}"; shift 2 ;;
    -zip)  COMPRESS="zip"; shift ;;
    -gz)   COMPRESS="gz";  shift ;;
    -h|--help) usage; exit 0 ;;
    *)     ARGS+=("$1"); shift ;;
  esac
done

pass_arg=()
[[ -n "$DB_PASSWORD" ]] && pass_arg+=("-p${DB_PASSWORD}")

timestamp() { date +%Y%m%d-%H%M%S; }

list_databases() {
  local ignore_pat="^($(echo "$IGNORE_DATABASES" | tr ' ' '|'))$"
  mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" "${pass_arg[@]}" -N -e "SHOW DATABASES;" \
    | grep -v -E "$ignore_pat"
}

export_one() {
  local db="$1"
  local ts pc base out
  ts="$(timestamp)"
  pc="$PC_NAME"
  base="${db}__${ts}__${pc}.sql"
  out="$EXPORT_DIR/$base"

  echo ">> Export $db -> $out"
  mysqldump -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" "${pass_arg[@]}" \
    $DUMP_OPTIONS --databases "$db" > "$out"

  case "$COMPRESS" in
    zip)
      zip -qm "$EXPORT_DIR/${base%.sql}.zip" "$out"
      echo "   compressé: $EXPORT_DIR/${base%.sql}.zip"
      ;;
    gz)
      gzip -9 "$out"
      echo "   compressé: $out.gz"
      ;;
    none)
      echo "   export sans compression"
      ;;
  esac
}

main() {
  local dbs=()

  # Mode interactif si aucun argument
  if ! $ALL && [[ ${#ARGS[@]} -eq 0 ]]; then
    echo "== Bases disponibles =="
    list_databases
    echo "======================="
    read -rp "Quelle base exporter ? " choice
    if [[ -z "$choice" ]]; then
      echo "Aucune base choisie, sortie."
      exit 1
    fi
    read -rp "Compresser ? (gz/zip/none) [gz]: " comp
    case "$comp" in
      gz|"") COMPRESS="gz" ;;
      zip)   COMPRESS="zip" ;;
      none)  COMPRESS="none" ;;
      *) echo "Option inconnue: $comp"; exit 1 ;;
    esac
    export_one "$choice"
    echo "OK: export terminé."
    exit 0
  fi

  # Mode normal
  if $ALL; then
    mapfile -t dbs < <(list_databases)
  else
    dbs=("${ARGS[@]}")
  fi

  if [[ ${#dbs[@]} -eq 0 ]]; then
    echo "Erreur: aucune base à exporter."
    exit 1
  fi

  for d in "${dbs[@]}"; do
    export_one "$d"
  done

  echo "OK: export terminé. Fichiers dans: $EXPORT_DIR"
}

main
