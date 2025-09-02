#!/usr/bin/env bash
# Lance bien avec bash :  ./import_db.sh
set -euo pipefail

# ──────────────────────────────────────────────────────────────────────────────
# import_db.sh — Import MariaDB/MySQL (.sql, .sql.gz, .zip, .tar.gz)
# - Mode interactif sans argument: liste ./exports via un menu 'select'
# - Sauvegarde UNIQUEMENT les bases qui seront touchées, puis import
# - Sauvegardes dans ./old_database/NOMDB__YYYYmmdd-HHMMSS__PC.sql.gz
# - Lit la config depuis .env (DB_HOST, DB_PORT, DB_USER, DB_PASSWORD)
# ──────────────────────────────────────────────────────────────────────────────

# Refus propre si lancé sans bash
if [[ -z "${BASH_VERSION:-}" ]]; then
  echo "Ce script nécessite bash. Lance:  bash import_db.sh" >&2
  exit 1
fi

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

EXPORT_DIR="$SCRIPT_DIR/exports"
OLD_DIR="$SCRIPT_DIR/old_database"
mkdir -p "$EXPORT_DIR" "$OLD_DIR"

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

usage() {
  cat <<'USAGE'
Usage:
  ./import_db.sh FICHIER [--db NOMDB] [--pc NOM]
  ./import_db.sh                 # mode interactif (parcourt ./exports)

FICHIER accepté:
  *.sql | *.sql.gz | *.zip | *.tar.gz

Options:
  --db NOM   Forcer la base cible (requis si le dump n'a pas CREATE DATABASE/USE)
  --pc NOM   Nom du PC pour le nom des sauvegardes (défaut: hostname)
  -h         Aide
USAGE
}

# Vérifs outils
for bin in mysql mysqldump gzip; do
  command -v "$bin" >/dev/null 2>&1 || { echo "Outil requis manquant: $bin" >&2; exit 1; }
done
command -v tar >/dev/null 2>&1 || true
command -v unzip >/dev/null 2>&1 || true

# Auth arg
pass_arg=()
[[ -n "${DB_PASSWORD}" ]] && pass_arg+=("-p${DB_PASSWORD}")

timestamp() { date +%Y%m%d-%H%M%S; }
PC_NAME="$(hostname)"
TARGET_DB=""
INPUT_FILE="${1-}"

shift || true
while [[ $# -gt 0 ]]; do
  case "$1" in
    --db) TARGET_DB="${2:?}"; shift 2 ;;
    --pc) PC_NAME="${2:?}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Option inconnue: $1" >&2; usage; exit 1 ;;
  esac
done

# Fonctions DB
db_exists() {
  local db="$1"
  mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" "${pass_arg[@]}" \
    -N -e "SHOW DATABASES LIKE '$db';" | grep -q "^$db$"
}

backup_existing_db() {
  local db="$1" ts="$2" pc="$3"
  local out="${OLD_DIR}/${db}__${ts}__${pc}.sql"
  echo ">> Sauvegarde de '$db' -> ${out}.gz" >&2
  mysqldump -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" "${pass_arg[@]}" \
    --single-transaction --routines --triggers --events --hex-blob \
    --databases "$db" > "$out"
  gzip -9 "$out"
}

drop_and_create_db() {
  local db="$1"
  echo ">> DROP/CREATE '$db'" >&2
  mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" "${pass_arg[@]}" -e "DROP DATABASE IF EXISTS \`$db\`;"
  mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" "${pass_arg[@]}" -e "CREATE DATABASE \`$db\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"
}

has_create_db_or_use() {
  grep -Eiq '^(CREATE[[:space:]]+(DATABASE|SCHEMA)|USE[[:space:]]+`?[^`]+`?;)' "$1"
}

extract_target_dbs_from_sql() {
  grep -Eio 'CREATE[[:space:]]+(DATABASE|SCHEMA)[[:space:]]+`?([A-Za-z0-9_]+)`?|USE[[:space:]]+`?([A-Za-z0-9_]+)`?;' "$1" \
    | sed -E 's/`//g;s/;//' \
    | awk '{print $NF}' \
    | sort -u
}

# Sélection interactive (tout l'affichage sur stderr; seul le résultat sur stdout)
choose_interactive_file() {
  echo "== Fichiers disponibles dans ./exports ==" >&2

  local files=()
  while IFS= read -r f; do
    files+=("$f")
  done < <(find "$EXPORT_DIR" -maxdepth 1 -type f \( -name "*.sql" -o -name "*.sql.gz" -o -name "*.zip" -o -name "*.tar.gz" \) | sort)

  if (( ${#files[@]} == 0 )); then
    echo "Aucun dump trouvé dans $EXPORT_DIR" >&2
    return 1
  fi

  local base_files=()
  for f in "${files[@]}"; do base_files+=("$(basename "$f")"); done

  local SELECTED_INDEX=
  PS3="Choisis un numéro: "
  {
    select fname in "${base_files[@]}"; do
      if [[ -n "${fname:-}" ]]; then
        SELECTED_INDEX=$(( REPLY - 1 ))
        break
      else
        echo "Sélection invalide." >&2
      fi
    done
  } 1>&2   # <-- tout le menu/prompt sur stderr

  echo "${files[$SELECTED_INDEX]}"   # <-- seul ceci va sur stdout
}

# Résoudre INPUT_FILE
if [[ -z "${INPUT_FILE}" ]]; then
  INPUT_FILE="$(choose_interactive_file)"
else
  # si chemin relatif non trouvé, tente dans exports/
  if [[ ! -f "$INPUT_FILE" && -f "$EXPORT_DIR/$INPUT_FILE" ]]; then
    INPUT_FILE="$EXPORT_DIR/$INPUT_FILE"
  fi
fi

if [[ -z "${INPUT_FILE}" || ! -f "${INPUT_FILE}" ]]; then
  echo "Fichier introuvable: ${INPUT_FILE:-<vide>}" >&2
  exit 1
fi

# Préparer fichiers SQL à importer
TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT

SQL_FILES=()

case "$INPUT_FILE" in
  *.sql)
    SQL_FILES+=("$INPUT_FILE")
    ;;
  *.sql.gz)
    gunzip -c "$INPUT_FILE" > "$TMP_DIR/$(basename "${INPUT_FILE%.gz}")"
    SQL_FILES+=("$TMP_DIR/$(basename "${INPUT_FILE%.gz}")")
    ;;
  *.tar.gz)
    tar -xzf "$INPUT_FILE" -C "$TMP_DIR"
    while IFS= read -r -d '' f; do
      case "$f" in
        *.sql) SQL_FILES+=("$f") ;;
        *.sql.gz)
          gunzip -c "$f" > "${f%.gz}"
          SQL_FILES+=("${f%.gz}")
          ;;
      esac
    done < <(find "$TMP_DIR" -type f \( -name "*.sql" -o -name "*.sql.gz" \) -print0)
    ;;
  *.zip)
    unzip -qq "$INPUT_FILE" -d "$TMP_DIR"
    while IFS= read -r -d '' f; do
      case "$f" in
        *.sql) SQL_FILES+=("$f") ;;
        *.sql.gz)
          gunzip -c "$f" > "${f%.gz}"
          SQL_FILES+=("${f%.gz}")
          ;;
      esac
    done < <(find "$TMP_DIR" -type f \( -name "*.sql" -o -name "*.sql.gz" \) -print0)
    ;;
  *)
    echo "Type de fichier non supporté: $INPUT_FILE" >&2
    exit 1
    ;;
esac

if [[ ${#SQL_FILES[@]} -eq 0 ]]; then
  echo "Aucun .sql détecté dans l’archive." >&2
  exit 1
fi

# Déterminer les DB touchées (sauvegarder uniquement celles-là)
declare -A TOUCHED_DBS=()
if [[ -n "$TARGET_DB" ]]; then
  TOUCHED_DBS["$TARGET_DB"]=1
else
  for sql in "${SQL_FILES[@]}"; do
    if has_create_db_or_use "$sql"; then
      while IFS= read -r dbname; do
        [[ -n "$dbname" ]] && TOUCHED_DBS["$dbname"]=1
      done < <(extract_target_dbs_from_sql "$sql")
    fi
  done
  if [[ ${#TOUCHED_DBS[@]} -eq 0 ]]; then
    read -rp "Le dump ne contient pas CREATE/USE. Nom de la base cible ? " TARGET_DB
    [[ -z "$TARGET_DB" ]] && { echo "Base cible requise." >&2; exit 1; }
    TOUCHED_DBS["$TARGET_DB"]=1
  fi
fi

ts="$(timestamp)"
for dbname in "${!TOUCHED_DBS[@]}"; do
  if db_exists "$dbname"; then
    backup_existing_db "$dbname" "$ts" "$PC_NAME"
  fi
done

# Import
for sql in "${SQL_FILES[@]}"; do
  echo "==> Import de: $sql" >&2

  if [[ -n "$TARGET_DB" ]]; then
    if db_exists "$TARGET_DB"; then
      drop_and_create_db "$TARGET_DB"
    else
      mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" "${pass_arg[@]}" \
        -e "CREATE DATABASE \`$TARGET_DB\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"
    fi
    echo ">> Import dans '$TARGET_DB'…" >&2
    mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" "${pass_arg[@]}" "$TARGET_DB" < "$sql"
  else
    echo ">> Import multi-DB (brut)…" >&2
    mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" "${pass_arg[@]}" < "$sql"
  fi
done

# Compresser tout .sql encore présent dans old_database/
find "$OLD_DIR" -type f -name "*.sql" -print0 | while IFS= read -r -d '' f; do
  gzip -9 "$f"
done

echo "OK: import terminé." >&2
echo "Sauvegardes (bases réellement touchées) dans: $OLD_DIR" >&2
