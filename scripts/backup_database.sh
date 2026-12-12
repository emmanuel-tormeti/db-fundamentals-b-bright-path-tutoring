#!/usr/bin/env bash

set -euo pipefail
umask 077

readonly CONTAINER="bright-path-postgres"

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname -- "$SCRIPT_DIR")"
readonly BACKUP_DIR="$PROJECT_ROOT/backups"

remote_file=""
tmp_dump=""
tmp_sum=""
orphan_sum=""

die() {
    echo "ERROR: $*" >&2
    exit 1
}

cleanup() {
    if [[ -n "$remote_file" ]]; then
        docker exec "$CONTAINER" rm -f -- "$remote_file" >/dev/null 2>&1 || true
    fi
    if [[ -n "$tmp_dump" ]]; then rm -f -- "$tmp_dump"; fi
    if [[ -n "$tmp_sum" ]]; then rm -f -- "$tmp_sum"; fi
    if [[ -n "$orphan_sum" ]]; then rm -f -- "$orphan_sum"; fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

container_env() {
    docker exec "$CONTAINER" printenv "$1" 2>/dev/null || true
}

command -v docker >/dev/null || die "docker is not installed or not on PATH"
command -v sha256sum >/dev/null || die "sha256sum is not installed"
[[ "$(docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null || true)" == "true" ]] \
    || die "container '$CONTAINER' is not running"

db_user="$(container_env POSTGRES_USER)"
db_name="$(container_env POSTGRES_DB)"
[[ -n "$db_user" ]] || db_user="postgres"
[[ -n "$db_name" ]] || db_name="$db_user"
[[ "$db_user" =~ ^[A-Za-z0-9_]+$ ]] || die "POSTGRES_USER in the container has unexpected characters"
[[ "$db_name" =~ ^[A-Za-z0-9_]+$ ]] || die "POSTGRES_DB in the container has unexpected characters"

mkdir -p -- "$BACKUP_DIR"

timestamp="$(date -u +%Y%m%dT%H%M%SZ)"
final_name="${db_name}_${timestamp}.dump"
final_dump="$BACKUP_DIR/$final_name"
final_sum="$final_dump.sha256"
[[ ! -e "$final_dump" && ! -e "$final_sum" ]] || die "backups/$final_name already exists; wait a second and retry"

tmp_dump="$(mktemp "$BACKUP_DIR/.${db_name}.XXXXXX.partial")"
remote_file="$(docker exec "$CONTAINER" mktemp /tmp/bright_path_backup.XXXXXX)" \
    || die "could not create a temporary file inside the container"

echo "Dumping database '$db_name'..."
docker exec "$CONTAINER" pg_dump -U "$db_user" -d "$db_name" -Fc -w -f "$remote_file" \
    || die "pg_dump failed; no backup was written"

echo "Verifying the archive with pg_restore --list..."
docker exec "$CONTAINER" pg_restore --list "$remote_file" >/dev/null \
    || die "pg_restore --list could not read the dump; no backup was written"

remote_hash="$(docker exec "$CONTAINER" sha256sum "$remote_file" | cut -d' ' -f1)" \
    || die "could not checksum the dump inside the container"

docker cp "$CONTAINER:$remote_file" "$tmp_dump" || die "could not copy the dump out of the container"
chmod 600 -- "$tmp_dump"

local_hash="$(sha256sum "$tmp_dump" | cut -d' ' -f1)"
[[ -n "$local_hash" && "$local_hash" == "$remote_hash" ]] \
    || die "the copied file does not match the verified dump; no backup was written"

tmp_sum="$(mktemp "$BACKUP_DIR/.${db_name}.XXXXXX.sha256.partial")"
printf '%s  %s\n' "$local_hash" "$final_name" > "$tmp_sum"

mv -- "$tmp_sum" "$final_sum"
tmp_sum=""
orphan_sum="$final_sum"
mv -- "$tmp_dump" "$final_dump"
tmp_dump=""
orphan_sum=""

echo "Backup written: backups/$final_name ($(du -h -- "$final_dump" | cut -f1))"
echo "Checksum file:  backups/$final_name.sha256"
echo "SHA-256:        $local_hash"