#!/usr/bin/env bash
# Creates and verifies the disposable test database. Never touches the main database.
# Usage: scripts/setup_test_database.sh [--reset]
set -euo pipefail

readonly CONTAINER="bright-path-postgres"
readonly DB_USER="postgres"
readonly MAIN_DB="bright_path_tutoring"
readonly TEST_DB="bright_path_tutoring_test"

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname -- "$SCRIPT_DIR")"
readonly SQL_DIR="$PROJECT_ROOT/sql"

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

usage() {
    echo "Usage: scripts/setup_test_database.sh [--reset]"
    echo "  (no option)  create $TEST_DB and apply sql/001-005, or verify it if it already exists"
    echo "  --reset      drop and rebuild $TEST_DB only"
}

die() {
    echo "ERROR: $*" >&2
    exit 1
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

[[ "$TEST_DB" =~ ^[a-z0-9_]+_test$ ]] || die "test database name must be lowercase letters, digits and underscores, ending in _test"
[[ "$TEST_DB" != "$MAIN_DB" ]] || die "the test database must not be the main database"

command -v docker >/dev/null || die "docker is not installed or not on PATH"
[[ "$(docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null || true)" == "true" ]] \
    || die "container '$CONTAINER' is not running"
for f in "${MIGRATIONS[@]}"; do
    [[ -r "$SQL_DIR/$f" ]] || die "migration file not readable: sql/$f"
done
psql_admin -tAc "SELECT 1" >/dev/null || die "cannot connect to PostgreSQL in container '$CONTAINER'"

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
