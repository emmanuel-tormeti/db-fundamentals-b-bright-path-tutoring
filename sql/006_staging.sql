BEGIN;

CREATE TABLE IF NOT EXISTS staging_sessions (
    source_row       integer GENERATED ALWAYS AS IDENTITY,
    source_file      text        NOT NULL DEFAULT 'sessions.csv',
    session_id       text,
    student_name     text,
    guardian_name    text,
    guardian_phone   text,
    guardian_email   text,
    tutor            text,
    subject          text,
    scheduled_for    text,
    duration_min     text,
    status           text,
    rescheduled_from text,
    hourly_rate_ghs  text,
    progress_notes   text,
    import_status    text        NOT NULL DEFAULT 'PENDING',
    issue_note       text,
    loaded_at        timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT pk_staging_sessions PRIMARY KEY (source_row),
    CONSTRAINT ck_staging_sessions_import_status
        CHECK (import_status IN ('PENDING', 'LOADED', 'HELD'))
);

CREATE TABLE IF NOT EXISTS staging_rate_changes (
    source_row     integer GENERATED ALWAYS AS IDENTITY,
    source_file    text        NOT NULL DEFAULT 'rate_changes.csv',
    student_name   text,
    old_rate_ghs   text,
    new_rate_ghs   text,
    effective_from text,
    changed_by     text,
    import_status  text        NOT NULL DEFAULT 'PENDING',
    issue_note     text,
    loaded_at      timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT pk_staging_rate_changes PRIMARY KEY (source_row),
    CONSTRAINT ck_staging_rate_changes_import_status
        CHECK (import_status IN ('PENDING', 'LOADED', 'HELD'))
);

CREATE TABLE IF NOT EXISTS staging_tutors (
    source_row    integer GENERATED ALWAYS AS IDENTITY,
    source_file   text        NOT NULL DEFAULT 'tutors.csv',
    tutor         text,
    subjects      text,
    import_status text        NOT NULL DEFAULT 'PENDING',
    issue_note    text,
    loaded_at     timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT pk_staging_tutors PRIMARY KEY (source_row),
    CONSTRAINT ck_staging_tutors_import_status
        CHECK (import_status IN ('PENDING', 'LOADED', 'HELD'))
);

COMMIT;