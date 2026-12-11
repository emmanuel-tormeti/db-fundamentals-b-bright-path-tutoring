BEGIN;

ALTER TABLE session
    ADD CONSTRAINT ck_session_type
        CHECK (session_type IN ('ONE_TO_ONE', 'GROUP')),
    ADD CONSTRAINT ck_session_status
        CHECK (status IN ('SCHEDULED', 'COMPLETED', 'NO_SHOW', 'CANCELLED', 'RESCHEDULED')),
    ADD CONSTRAINT ck_session_times
        CHECK (ends_at > starts_at),
    ADD CONSTRAINT ck_session_not_self_reschedule
        CHECK (rescheduled_from_session_id IS DISTINCT FROM session_id);

ALTER TABLE session_student
    ADD CONSTRAINT ck_session_student_attendance
        CHECK (attendance_status IN ('ATTENDED', 'NO_SHOW', 'CANCELLED')),
    ADD CONSTRAINT ck_session_student_charge
        CHECK (charged_hourly_rate_ghs IS NULL OR COALESCE(attendance_status, '') = 'ATTENDED');

ALTER TABLE student_rate
    ADD CONSTRAINT ck_student_rate_positive
        CHECK (hourly_rate_ghs > 0);

COMMIT;