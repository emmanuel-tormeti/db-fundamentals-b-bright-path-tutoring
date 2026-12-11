#!/usr/bin/env bash
# Loads data/*.csv into the staging tables in one transaction.


set -euo pipefail

readonly CONTAINER="bright-path-postgres"
readonly DB_NAME="bright_path_tutoring"
readonly DB_USER="postgres"

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname -- "$SCRIPT_DIR")"
readonly DATA_DIR="$PROJECT_ROOT/data"

readonly SESSIONS_CSV="$DATA_DIR/sessions.csv"
readonly RATES_CSV="$DATA_DIR/rate_changes.csv"
readonly TUTORS_CSV="$DATA_DIR/tutors.csv"


readonly SESSIONS_HEADER="session_id,student_name,guardian_name,guardian_phone,guardian_email,tutor,subject,scheduled_for,duration_min,status,rescheduled_from,hourly_rate_ghs,progress_notes"
readonly RATES_HEADER="student_name,old_rate_ghs,new_rate_ghs,effective_from,changed_by"
readonly TUTORS_HEADER="tutor,subjects"

die() {
    echo "ERROR: $*" >&2
    exit 1
}

psql_db() {
    docker exec -i "$CONTAINER" psql -U "$DB_USER" -d "$DB_NAME" -v ON_ERROR_STOP=1 "$@"
}

data_rows() {
    awk 'END { print NR - 1 }' "$1"
}

check_csv() {
    local name="$1" path="$2" expected="$3" header rows
    [[ -f "$path" ]] || die "$name not found at $path"
    [[ -r "$path" ]] || die "$name is not readable: $path"
    header="$(head -n 1 "$path" | tr -d '\r')"
    [[ "$header" == "$expected" ]] || die "$name header mismatch (check column names, BOM or Windows line endings)
  expected: $expected
  found:    $header"
    rows="$(data_rows "$path")"
    (( rows >= 1 )) || die "$name has no data rows"
}


command -v docker >/dev/null || die "docker is not installed or not on PATH"
[[ "$(docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null || true)" == "true" ]] \
    || die "container '$CONTAINER' is not running"
[[ "$(psql_db -tAc "SELECT count(*) FROM pg_tables WHERE schemaname = 'public' AND tablename IN ('staging_sessions', 'staging_rate_changes', 'staging_tutors')")" == "3" ]] \
    || die "cannot reach '$DB_NAME' or the staging tables are missing (apply sql/006_staging.sql first)"

check_csv "sessions.csv" "$SESSIONS_CSV" "$SESSIONS_HEADER"
check_csv "rate_changes.csv" "$RATES_CSV" "$RATES_HEADER"
check_csv "tutors.csv" "$TUTORS_CSV" "$TUTORS_HEADER"

N_SESSIONS="$(data_rows "$SESSIONS_CSV")"
N_RATES="$(data_rows "$RATES_CSV")"
N_TUTORS="$(data_rows "$TUTORS_CSV")"

echo "Pre-flight checks passed:"
echo "  sessions.csv       $N_SESSIONS data rows"
echo "  rate_changes.csv   $N_RATES data rows"
echo "  tutors.csv         $N_TUTORS data rows"

# ---- One SQL stream: guard, truncate, three COPYs, verify, commit ----
emit_load_sql() {
    cat <<SQL
BEGIN;
LOCK TABLE staging_sessions, staging_rate_changes, staging_tutors IN ACCESS EXCLUSIVE MODE;

DO \$\$
DECLARE
    v_count bigint;
BEGIN
    SELECT (SELECT count(*) FROM staging_sessions     WHERE import_status <> 'PENDING')
         + (SELECT count(*) FROM staging_rate_changes WHERE import_status <> 'PENDING')
         + (SELECT count(*) FROM staging_tutors       WHERE import_status <> 'PENDING')
      INTO v_count;
    IF v_count > 0 THEN
        RAISE EXCEPTION 'Refusing to reload staging: % row(s) have an import_status other than PENDING (HELD or LOADED decisions would be lost). Nothing was changed.', v_count;
    END IF;
END
\$\$;

TRUNCATE staging_sessions, staging_rate_changes, staging_tutors RESTART IDENTITY;

COPY staging_sessions (${SESSIONS_HEADER}) FROM STDIN WITH (FORMAT csv, HEADER true);
SQL
    tr -d '\r' < "$SESSIONS_CSV"
    printf '\\.\n'
    echo "COPY staging_rate_changes (${RATES_HEADER}) FROM STDIN WITH (FORMAT csv, HEADER true);"
    tr -d '\r' < "$RATES_CSV"
    printf '\\.\n'
    echo "COPY staging_tutors (${TUTORS_HEADER}) FROM STDIN WITH (FORMAT csv, HEADER true);"
    tr -d '\r' < "$TUTORS_CSV"
    printf '\\.\n'
    cat <<SQL

DO \$\$
DECLARE
    r record;
BEGIN
    FOR r IN
        SELECT 'staging_sessions' AS name, ${N_SESSIONS} AS expected, count(*) AS actual,
               min(source_row) AS first_row, max(source_row) AS last_row FROM staging_sessions
        UNION ALL
        SELECT 'staging_rate_changes', ${N_RATES}, count(*), min(source_row), max(source_row) FROM staging_rate_changes
        UNION ALL
        SELECT 'staging_tutors', ${N_TUTORS}, count(*), min(source_row), max(source_row) FROM staging_tutors
    LOOP
        IF r.actual <> r.expected OR r.first_row IS DISTINCT FROM 1 OR r.last_row IS DISTINCT FROM r.actual THEN
            RAISE EXCEPTION '%: expected % rows, loaded %, source_row range %..%',
                r.name, r.expected, r.actual, r.first_row, r.last_row;
        END IF;
    END LOOP;
END
\$\$;

COMMIT;
SQL
}

if ! emit_load_sql | psql_db; then
    die "load failed; the transaction was not committed and staging is unchanged"
fi

psql_db -c "SELECT 'staging_sessions' AS table_name, count(*) AS rows, min(source_row) AS first_row, max(source_row) AS last_row FROM staging_sessions
UNION ALL SELECT 'staging_rate_changes', count(*), min(source_row), max(source_row) FROM staging_rate_changes
UNION ALL SELECT 'staging_tutors', count(*), min(source_row), max(source_row) FROM staging_tutors;"
echo "Staging load complete."
