#!/usr/bin/env bash
# Verify a PostgreSQL backup by restoring it into a temporary database.
# Usage: scripts/verify_backup.sh backups/<backup-file>.dump

set -euo pipefail
umask 077

readonly CONTAINER="bright-path-postgres"
readonly TEMP_DB_PREFIX="bright_path_verify_"
readonly TEMP_DB_PATTERN='^bright_path_verify_[0-9]{8}T[0-9]{6}Z_[0-9a-f]{8}$'

temp_db=""
remote_file=""
db_user=""

die() {
    echo "ERROR: $*" >&2
    exit 1
}

cleanup() {
    if [[ -n "$temp_db" ]]; then
        if ! docker exec "$CONTAINER" dropdb \
            -U "$db_user" -w --if-exists "$temp_db" >/dev/null 2>&1; then
            echo "WARNING: Could not remove temporary database: $temp_db" >&2
        fi
    fi

    if [[ -n "$remote_file" ]]; then
        docker exec "$CONTAINER" rm -f -- "$remote_file" >/dev/null 2>&1 || true
    fi
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

psql_admin() {
    docker exec "$CONTAINER" psql \
        -U "$db_user" -d postgres -w \
        -v ON_ERROR_STOP=1 -tA "$@"
}

psql_temp() {
    docker exec "$CONTAINER" psql \
        -U "$db_user" -d "$temp_db" -w \
        -v ON_ERROR_STOP=1 -tA "$@"
}

[[ $# -eq 1 ]] || die "Usage: $0 <backup-file.dump>"

backup_arg="$1"
[[ -f "$backup_arg" && -r "$backup_arg" ]] || die "Backup file not found or unreadable"

backup_dir="$(cd -- "$(dirname -- "$backup_arg")" && pwd)"
backup_name="$(basename -- "$backup_arg")"
backup_path="$backup_dir/$backup_name"
checksum_path="$backup_path.sha256"

[[ "$backup_name" =~ ^bright_path_tutoring_[0-9]{8}T[0-9]{6}Z\.dump$ ]] \
    || die "Unexpected backup filename"

command -v docker >/dev/null || die "Docker is not installed"
command -v sha256sum >/dev/null || die "sha256sum is not installed"

[[ "$(docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null || true)" == "true" ]] \
    || die "PostgreSQL container is not running"

db_user="$(docker exec "$CONTAINER" printenv POSTGRES_USER 2>/dev/null || true)"
[[ -n "$db_user" ]] || db_user="postgres"
[[ "$db_user" =~ ^[A-Za-z0-9_]+$ ]] || die "Unexpected database username"

start_seconds=$SECONDS

echo "[1/4] Checking backup checksum..."

[[ -f "$checksum_path" ]] || die "Checksum file is missing"
[[ "$(awk 'NR == 1 { print $2 }' "$checksum_path")" == "$backup_name" ]] \
    || die "Checksum file refers to a different backup"

(cd "$backup_dir" && sha256sum -c -- "$backup_name.sha256") \
    || die "Backup checksum verification failed"

echo "[2/4] Checking archive and preparing temporary database..."

remote_file="$(docker exec "$CONTAINER" mktemp /tmp/bright_path_verify.XXXXXX)"
docker exec "$CONTAINER" rm -f -- "$remote_file"
docker cp "$backup_path" "$CONTAINER:$remote_file" >/dev/null

docker exec "$CONTAINER" pg_restore --list "$remote_file" >/dev/null \
    || die "PostgreSQL cannot read this backup archive"

candidate="${TEMP_DB_PREFIX}$(date -u +%Y%m%dT%H%M%SZ)_$(printf '%04x%04x' "$RANDOM" "$RANDOM")"

[[ "$candidate" =~ $TEMP_DB_PATTERN ]] || die "Invalid temporary database name"

existing="$(psql_admin -c "SELECT 1 FROM pg_database WHERE datname = '$candidate'")"
[[ -z "$existing" ]] || die "Temporary database name already exists; retry"

docker exec "$CONTAINER" createdb -U "$db_user" -w "$candidate" \
    || die "Could not create temporary recovery database"

temp_db="$candidate"

echo "[3/4] Restoring backup..."

docker exec "$CONTAINER" pg_restore \
    -U "$db_user" -d "$temp_db" -w \
    --exit-on-error --no-owner --no-privileges "$remote_file" \
    || die "Backup restoration failed"

echo "[4/4] Checking restored tables and records..."

table_names="$(psql_temp -c \
    "SELECT quote_ident(tablename) FROM pg_tables WHERE schemaname = 'public' ORDER BY tablename")"

[[ -n "$table_names" ]] || die "Restored database contains no public tables"

mapfile -t tables <<< "$table_names"

total_rows=0

for table in "${tables[@]}"; do
    count="$(psql_temp -c "SELECT count(*) FROM public.$table")"

    [[ "$count" =~ ^[0-9]+$ ]] || die "Could not count records in $table"

    printf '  %-25s %s row(s)\n' "$table" "$count"
    total_rows=$((total_rows + count))
done

echo
echo "BACKUP RESTORATION VERIFIED"
echo "Tables checked: ${#tables[@]}"
echo "Total records:  $total_rows"
echo "Elapsed:        $((SECONDS - start_seconds)) second(s) (checksum, restore and checks; excludes cleanup)"
echo "Temporary recovery database will now be removed: $temp_db"
