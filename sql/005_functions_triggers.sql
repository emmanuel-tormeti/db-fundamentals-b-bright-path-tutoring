BEGIN;

ALTER TABLE session
    ADD CONSTRAINT ex_session_tutor_overlap
    EXCLUDE USING gist (tutor_id WITH =, tstzrange(starts_at, ends_at) WITH &&)
    WHERE (status IN ('SCHEDULED', 'COMPLETED', 'NO_SHOW'));

CREATE FUNCTION student_slot_blocked(p_status text, p_attendance text)
RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
    SELECT COALESCE(
        (p_status = 'SCHEDULED' AND p_attendance IS NULL)
        OR (p_status = 'COMPLETED' AND p_attendance IN ('ATTENDED', 'NO_SHOW'))
        OR (p_status = 'NO_SHOW' AND p_attendance = 'NO_SHOW'),
        false)
$$;

CREATE FUNCTION forbid_change() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION '% on % is not allowed', TG_OP, TG_TABLE_NAME
        USING ERRCODE = 'restrict_violation';
END
$$;

CREATE FUNCTION protect_session() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.session_id <> OLD.session_id
       OR NEW.tutor_id <> OLD.tutor_id
       OR NEW.starts_at <> OLD.starts_at
       OR NEW.ends_at <> OLD.ends_at
       OR NEW.rescheduled_from_session_id IS DISTINCT FROM OLD.rescheduled_from_session_id THEN
        RAISE EXCEPTION 'session %: tutor, time and replacement link cannot change; create a replacement session', OLD.session_id
            USING ERRCODE = 'restrict_violation';
    END IF;
    RETURN NEW;
END
$$;

CREATE FUNCTION protect_session_student() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.session_id <> OLD.session_id OR NEW.student_id <> OLD.student_id THEN
        RAISE EXCEPTION 'participation keys cannot change'
            USING ERRCODE = 'restrict_violation';
    END IF;
    RETURN NEW;
END
$$;


CREATE FUNCTION validate_session(p_session_id bigint) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    v_session   session%ROWTYPE;
    v_n         int;
    v_null      int;
    v_attended  int;
    v_no_show   int;
    v_cancelled int;
    v_student   bigint;
    v_conflict  record;
BEGIN
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'session rules require READ COMMITTED isolation'
            USING ERRCODE = 'check_violation';
    END IF;

    SELECT * INTO v_session FROM session WHERE session_id = p_session_id FOR NO KEY UPDATE;
    IF NOT FOUND THEN
        RETURN;
    END IF;

    SELECT count(*),
           count(*) FILTER (WHERE attendance_status IS NULL),
           count(*) FILTER (WHERE attendance_status = 'ATTENDED'),
           count(*) FILTER (WHERE attendance_status = 'NO_SHOW'),
           count(*) FILTER (WHERE attendance_status = 'CANCELLED')
      INTO v_n, v_null, v_attended, v_no_show, v_cancelled
      FROM session_student
     WHERE session_id = p_session_id;

    IF (v_session.session_type = 'ONE_TO_ONE' AND v_n <> 1)
       OR (v_session.session_type = 'GROUP' AND v_n < 2) THEN
        RAISE EXCEPTION 'session %: % session cannot have % students',
            p_session_id, v_session.session_type, v_n
            USING ERRCODE = 'check_violation';
    END IF;

    IF NOT (
        CASE v_session.status
            WHEN 'SCHEDULED'   THEN v_attended = 0 AND v_no_show = 0 AND v_null >= 1
            WHEN 'COMPLETED'   THEN v_null = 0 AND v_attended >= 1
            WHEN 'NO_SHOW'     THEN v_null = 0 AND v_attended = 0 AND v_no_show >= 1
            WHEN 'CANCELLED'   THEN v_cancelled = v_n
            WHEN 'RESCHEDULED' THEN v_attended = 0 AND v_no_show = 0
        END
    ) THEN
        RAISE EXCEPTION 'session %: attendance does not match status %', p_session_id, v_session.status
            USING ERRCODE = 'check_violation';
    END IF;

    IF v_session.status = 'RESCHEDULED'
       AND NOT EXISTS (SELECT 1 FROM session WHERE rescheduled_from_session_id = p_session_id) THEN
        RAISE EXCEPTION 'session % is RESCHEDULED but has no replacement', p_session_id
            USING ERRCODE = 'check_violation';
    END IF;
    IF v_session.status <> 'RESCHEDULED'
       AND EXISTS (SELECT 1 FROM session WHERE rescheduled_from_session_id = p_session_id) THEN
        RAISE EXCEPTION 'session % has a replacement but is not RESCHEDULED', p_session_id
            USING ERRCODE = 'check_violation';
    END IF;
    IF v_session.rescheduled_from_session_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM session
                        WHERE session_id = v_session.rescheduled_from_session_id
                          AND status = 'RESCHEDULED') THEN
        RAISE EXCEPTION 'session % replaces a session that is not RESCHEDULED', p_session_id
            USING ERRCODE = 'check_violation';
    END IF;

    FOR v_student IN
        SELECT student_id FROM session_student
         WHERE session_id = p_session_id
           AND student_slot_blocked(v_session.status, attendance_status)
         ORDER BY student_id
    LOOP
        PERFORM 1 FROM student WHERE student_id = v_student FOR NO KEY UPDATE;
    END LOOP;

    SELECT mine.student_id, theirs.session_id AS other_session_id
      INTO v_conflict
      FROM session_student mine
      JOIN session_student theirs
        ON theirs.student_id = mine.student_id AND theirs.session_id <> mine.session_id
      JOIN session s ON s.session_id = theirs.session_id
     WHERE mine.session_id = p_session_id
       AND student_slot_blocked(v_session.status, mine.attendance_status)
       AND student_slot_blocked(s.status, theirs.attendance_status)
       AND s.starts_at < v_session.ends_at
       AND v_session.starts_at < s.ends_at
     ORDER BY mine.student_id
     LIMIT 1;
    IF FOUND THEN
        RAISE EXCEPTION 'student % is already booked in overlapping session % (session %)',
            v_conflict.student_id, v_conflict.other_session_id, p_session_id
            USING ERRCODE = 'check_violation';
    END IF;
END
$$;

CREATE FUNCTION validate_session_trigger() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    PERFORM validate_session(NEW.session_id);
    RETURN NULL;
END
$$;

CREATE CONSTRAINT TRIGGER trg_session_validate
    AFTER INSERT OR UPDATE ON session
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION validate_session_trigger();

CREATE CONSTRAINT TRIGGER trg_session_student_validate
    AFTER INSERT OR UPDATE ON session_student
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION validate_session_trigger();

CREATE TRIGGER trg_student_rate_append_only
    BEFORE UPDATE OR DELETE ON student_rate
    FOR EACH ROW EXECUTE FUNCTION forbid_change();

CREATE TRIGGER trg_session_change_append_only
    BEFORE UPDATE OR DELETE ON session_change
    FOR EACH ROW EXECUTE FUNCTION forbid_change();

CREATE TRIGGER trg_session_no_delete
    BEFORE DELETE ON session
    FOR EACH ROW EXECUTE FUNCTION forbid_change();

CREATE TRIGGER trg_session_student_no_delete
    BEFORE DELETE ON session_student
    FOR EACH ROW EXECUTE FUNCTION forbid_change();

CREATE TRIGGER trg_session_protect
    BEFORE UPDATE ON session
    FOR EACH ROW EXECUTE FUNCTION protect_session();

CREATE TRIGGER trg_session_student_protect
    BEFORE UPDATE ON session_student
    FOR EACH ROW EXECUTE FUNCTION protect_session_student();

COMMIT;