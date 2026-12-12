#!/usr/bin/env bash
# Creates and verifies the disposable test database. Never touches the main database.
# Configuration (the env file is parsed, never executed):
#   POSTGRES_DB, POSTGRES_USER  required; read only from the env file so they match the container
#   BRIGHT_PATH_TEST_DB         environment variable, then env file, default bright_path_tutoring_test
#   BRIGHT_PATH_ENV_FILE        optional, alternative path to the env file
# Usage: scripts/setup_test_database.sh [--reset]
set -euo pipefail

readonly COMPOSE_SERVICE="db"
readonly DEFAULT_TEST_DB="bright_path_tutoring_test"

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname -- "$SCRIPT_DIR")"
readonly SQL_DIR="$PROJECT_ROOT/sql"
readonly COMPOSE_FILE="$PROJECT_ROOT/compose.yaml"
readonly ENV_FILE="${BRIGHT_PATH_ENV_FILE:-$PROJECT_ROOT/.env}"

readonly -a MIGRATIONS=(
    001_extensions.sql
    002_core_tables.sql
    003_dependent_tables.sql
    004_constraints.sql
    005_functions_triggers.sql
)

readonly VERIFY_SQL="
WITH expected(kind, name) AS (VALUES
    ('extension', 'btree_gist'),
    ('table', 'guardian'), ('table', 'student'), ('table', 'tutor'), ('table', 'subject'),
    ('table', 'tutor_subject'), ('table', 'app_user'), ('table', 'student_rate'), ('table', 'session'),
    ('table', 'session_student'), ('table', 'progress_note'), ('table', 'session_change'),
    ('constraint', 'ex_session_tutor_overlap'), ('constraint', 'uq_session_rescheduled_from'),
    ('constraint', 'ck_session_not_self_reschedule'), ('constraint', 'ck_session_status'),
    ('constraint', 'ck_session_times'), ('constraint', 'ck_session_type'),
    ('constraint', 'ck_session_student_attendance'), ('constraint', 'ck_session_student_charge'),
    ('constraint', 'ck_student_rate_positive'), ('constraint', 'ck_guardian_email_lowercase'),
    ('constraint', 'uq_subject_name'), ('constraint', 'fk_student_guardian'),
    ('constraint', 'fk_session_tutor'), ('constraint', 'fk_session_student_student'),
    ('constraint', 'fk_session_change_participant'),
    ('trigger', 'trg_session_validate'), ('trigger', 'trg_session_student_validate'),
    ('trigger', 'trg_session_protect'), ('trigger', 'trg_session_student_protect'),
    ('trigger', 'trg_session_no_delete'), ('trigger', 'trg_session_student_no_delete'),
    ('trigger', 'trg_student_rate_append_only'), ('trigger', 'trg_session_change_append_only'),
    ('function', 'forbid_change'), ('function', 'protect_session'), ('function', 'protect_session_student'),
    ('function', 'validate_session'), ('function', 'validate_session_trigger'),
    ('function', 'student_slot_blocked')
)
SELECT e.kind || ': ' || e.name
  FROM expected e
 WHERE NOT CASE e.kind
        WHEN 'extension' THEN EXISTS (
            SELECT 1 FROM pg_extension x WHERE x.extname = e.name)
        WHEN 'table' THEN EXISTS (
            SELECT 1 FROM pg_tables t WHERE t.schemaname = 'public' AND t.tablename = e.name)
        WHEN 'constraint' THEN EXISTS (
            SELECT 1 FROM pg_constraint c JOIN pg_namespace n ON n.oid = c.connamespace
             WHERE n.nspname = 'public' AND c.conname = e.name)
        WHEN 'trigger' THEN EXISTS (
            SELECT 1 FROM pg_trigger g
              JOIN pg_class r ON r.oid = g.tgrelid
              JOIN pg_namespace n ON n.oid = r.relnamespace
             WHERE n.nspname = 'public' AND g.tgname = e.name AND NOT g.tgisinternal)
        WHEN 'function' THEN EXISTS (
            SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
             WHERE n.nspname = 'public' AND p.proname = e.name)
       END
 ORDER BY 1"

readonly ENV_LINE_RE='^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*=(.*)$'
readonly DOUBLE_QUOTED_RE='^"(.*)"$'
readonly SINGLE_QUOTED_RE="^'(.*)'\$"

usage() {
    echo "Usage: scripts/setup_test_database.sh [--reset]"
    echo "  (no option)  create the test database and apply sql/001-005, or verify it if it already exists"
    echo "  --reset      drop and rebuild the test database only"
    echo "The test database is BRIGHT_PATH_TEST_DB (default $DEFAULT_TEST_DB)."
}

die() {
    echo "ERROR: $*" >&2
    exit 1
}

# Prints the last value assigned to the given key in the env file. Nothing in the file is executed.
env_file_value() {
    local wanted="$1" line key value result=""
    [[ -r "$ENV_FILE" ]] || return 0
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        line="${line#$'\xEF\xBB\xBF'}"
        [[ "$line" =~ $ENV_LINE_RE ]] || continue
        key="${BASH_REMATCH[2]}"
        [[ "$key" == "$wanted" ]] || continue
        value="${BASH_REMATCH[3]}"
        value="${value#"${value%%[![:space:]]*}"}"
        value="${value%"${value##*[![:space:]]}"}"
        if [[ "$value" =~ $DOUBLE_QUOTED_RE || "$value" =~ $SINGLE_QUOTED_RE ]]; then
            value="${BASH_REMATCH[1]}"
        fi
        result="$value"
    done < "$ENV_FILE"
    printf '%s' "$result"
}

# A non-empty environment variable wins over the env file; the default applies if neither is set.
setting() {
    local name="$1" default="$2" value
    if [[ -n "${!name:-}" ]]; then
        value="${!name}"
    else
        value="$(env_file_value "$name")"
    fi
    printf '%s' "${value:-$default}"
}

psql_admin() {
    docker exec -i "$CONTAINER" psql -U "$DB_USER" -d postgres -v ON_ERROR_STOP=1 "$@"
}

psql_test() {
    docker exec -i "$CONTAINER" psql -U "$DB_USER" -d "$TEST_DB" -v ON_ERROR_STOP=1 "$@"
}

verify_schema() {
    local missing
    missing="$(psql_test -tA -c "$VERIFY_SQL")" || die "could not run the schema check on $TEST_DB"
    if [[ -n "$missing" ]]; then
        echo "Missing from $TEST_DB:" >&2
        sed 's/^/  /' <<<"$missing" >&2
        return 1
    fi
}

reset=false
for arg in "$@"; do
    case "$arg" in
        --reset) reset=true ;;
        -h | --help) usage; exit 0 ;;
        *) usage >&2; die "unknown option: $arg" ;;
    esac
done

DB_USER="$(env_file_value POSTGRES_USER)"
MAIN_DB="$(env_file_value POSTGRES_DB)"
TEST_DB="$(setting BRIGHT_PATH_TEST_DB "$DEFAULT_TEST_DB")"
readonly DB_USER MAIN_DB TEST_DB

[[ -n "$DB_USER" ]] || die "POSTGRES_USER is not set in the env file"
[[ -n "$MAIN_DB" ]] || die "POSTGRES_DB is not set in the env file"
[[ "$DB_USER" =~ ^[A-Za-z0-9_]+$ ]] || die "POSTGRES_USER may contain only letters, digits and underscores"
[[ "$MAIN_DB" =~ ^[A-Za-z0-9_]+$ ]] || die "POSTGRES_DB may contain only letters, digits and underscores"
[[ "$TEST_DB" =~ ^[a-z0-9_]+_test$ ]] || die "BRIGHT_PATH_TEST_DB must be lowercase letters, digits and underscores, ending in _test"
(( ${#TEST_DB} <= 63 )) || die "BRIGHT_PATH_TEST_DB must be at most 63 characters"
[[ "${TEST_DB,,}" != "${MAIN_DB,,}" ]] || die "the test database must not be the main database"

command -v docker >/dev/null || die "docker is not installed or not on PATH"
docker compose version >/dev/null 2>&1 || die "the docker compose plugin is not available"
[[ -r "$COMPOSE_FILE" ]] || die "compose file not readable: compose.yaml"

container_id="$(docker compose --project-directory "$PROJECT_ROOT" -f "$COMPOSE_FILE" ps -q "$COMPOSE_SERVICE")" \
    || die "could not query Docker Compose for the '$COMPOSE_SERVICE' service"
[[ -n "$container_id" ]] || die "no running container for the '$COMPOSE_SERVICE' service; start it with: docker compose up -d"
[[ "$container_id" != *$'\n'* ]] || die "more than one container matches the '$COMPOSE_SERVICE' service"
[[ "$(docker inspect -f '{{.State.Running}}' "$container_id" 2>/dev/null || true)" == "true" ]] \
    || die "the '$COMPOSE_SERVICE' container is not running"
container_name="$(docker inspect -f '{{.Name}}' "$container_id")" || die "could not inspect the '$COMPOSE_SERVICE' container"
CONTAINER="$container_id"
readonly CONTAINER
echo "Container: ${container_name#/} (service '$COMPOSE_SERVICE')  Test database: $TEST_DB"

for f in "${MIGRATIONS[@]}"; do
    [[ -r "$SQL_DIR/$f" ]] || die "migration file not readable: sql/$f"
done
psql_admin -tAc "SELECT 1" >/dev/null || die "cannot connect to PostgreSQL in the '$COMPOSE_SERVICE' container"

if [[ "$reset" == true ]]; then
    echo "Dropping $TEST_DB (if it exists)..."
    if ! docker exec -i "$CONTAINER" dropdb -U "$DB_USER" --if-exists "$TEST_DB"; then
        die "could not drop $TEST_DB; close any session still connected to it and retry"
    fi
fi

exists="$(psql_admin -tAc "SELECT 1 FROM pg_database WHERE datname = '$TEST_DB'")"

if [[ "$exists" == "1" ]]; then
    echo "$TEST_DB already exists; verifying its schema (no migrations are rerun)..."
    verify_schema || die "$TEST_DB does not match the expected schema; rebuild it with --reset"
    echo "Schema verified. $TEST_DB is ready."
    exit 0
fi

echo "Creating $TEST_DB..."
docker exec -i "$CONTAINER" createdb -U "$DB_USER" "$TEST_DB" || die "could not create $TEST_DB"

for f in "${MIGRATIONS[@]}"; do
    echo "Applying $f..."
    if ! psql_test -q < "$SQL_DIR/$f"; then
        die "$f failed; $TEST_DB is partly built, so rebuild it with --reset"
    fi
done

verify_schema || die "$TEST_DB was created but the schema check failed; rebuild it with --reset"
echo "Schema verified. $TEST_DB is ready."
