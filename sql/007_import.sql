BEGIN;

DO $$
DECLARE
    v_rows bigint;
BEGIN
    SELECT (SELECT count(*) FROM guardian) + (SELECT count(*) FROM student)
         + (SELECT count(*) FROM tutor) + (SELECT count(*) FROM subject)
         + (SELECT count(*) FROM tutor_subject) + (SELECT count(*) FROM app_user)
         + (SELECT count(*) FROM student_rate) + (SELECT count(*) FROM session)
         + (SELECT count(*) FROM session_student) + (SELECT count(*) FROM progress_note)
         + (SELECT count(*) FROM session_change)
      INTO v_rows;
    IF v_rows > 0 THEN
        RAISE EXCEPTION '007 requires empty canonical tables; found % row(s)', v_rows;
    END IF;

    IF (SELECT array_agg(session_id ORDER BY session_id::bigint)
          FROM staging_sessions WHERE import_status = 'HELD') IS DISTINCT FROM ARRAY['39', '40'] THEN
        RAISE EXCEPTION 'Expected exactly sessions 39 and 40 to be HELD in staging_sessions';
    END IF;
    IF EXISTS (SELECT 1 FROM staging_sessions WHERE import_status NOT IN ('PENDING', 'HELD'))
       OR EXISTS (SELECT 1 FROM staging_rate_changes WHERE import_status <> 'PENDING')
       OR EXISTS (SELECT 1 FROM staging_tutors WHERE import_status <> 'PENDING') THEN
        RAISE EXCEPTION 'Staging contains rows that are neither PENDING nor the two HELD sessions';
    END IF;
    IF (SELECT count(*) FROM staging_sessions WHERE import_status = 'PENDING') <> 39
       OR (SELECT count(*) FROM staging_rate_changes) <> 2
       OR (SELECT count(*) FROM staging_tutors) <> 4 THEN
        RAISE EXCEPTION 'Unexpected staging row counts (expected 39 pending sessions, 2 rate changes, 4 tutors)';
    END IF;
END
$$;

CREATE TEMP TABLE import_session ON COMMIT DROP AS
SELECT source_row,
       session_id::bigint                                              AS session_id,
       btrim(student_name)                                             AS student_name,
       btrim(guardian_name)                                            AS guardian_name,
       btrim(guardian_phone)                                           AS guardian_phone,
       NULLIF(lower(btrim(guardian_email)), '')                        AS guardian_email,
       btrim(tutor)                                                    AS tutor,
       btrim(subject)                                                  AS subject,
       btrim(scheduled_for)::timestamp AT TIME ZONE 'Africa/Accra'     AS starts_at,
       (btrim(scheduled_for)::timestamp + btrim(duration_min)::int * interval '1 minute')
           AT TIME ZONE 'Africa/Accra'                                 AS ends_at,
       btrim(status)                                                   AS csv_status,
       CASE btrim(status)
            WHEN 'COMPLETED'   THEN 'ATTENDED'
            WHEN 'CANCELLED'   THEN 'CANCELLED'
            WHEN 'NO_SHOW'     THEN 'NO_SHOW'
            WHEN 'RESCHEDULED' THEN NULL
       END                                                             AS attendance_status,
       NULLIF(btrim(rescheduled_from), '')::timestamp AT TIME ZONE 'Africa/Accra' AS rescheduled_from_starts_at,
       btrim(hourly_rate_ghs)::numeric(8,2)                            AS csv_rate,
       NULLIF(btrim(progress_notes), '')                               AS note,
       NULL::bigint                                                    AS predecessor_id
FROM staging_sessions
WHERE import_status = 'PENDING';

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM import_session GROUP BY session_id HAVING count(*) > 1) THEN
        RAISE EXCEPTION 'Duplicate session_id in pending staging rows';
    END IF;
    IF EXISTS (SELECT 1 FROM import_session WHERE session_id IN (39, 40)) THEN
        RAISE EXCEPTION 'Held sessions 39/40 must not be imported';
    END IF;
    IF EXISTS (SELECT 1 FROM import_session
                WHERE csv_status NOT IN ('COMPLETED', 'CANCELLED', 'NO_SHOW', 'RESCHEDULED')) THEN
        RAISE EXCEPTION 'Unmapped session status in staging';
    END IF;
    IF EXISTS (SELECT 1 FROM import_session GROUP BY student_name
               HAVING count(DISTINCT (guardian_name, guardian_phone, guardian_email)) > 1) THEN
        RAISE EXCEPTION 'A student has more than one guardian in the source data';
    END IF;
    IF EXISTS (SELECT 1 FROM import_session GROUP BY guardian_name, guardian_phone
               HAVING count(DISTINCT guardian_email) > 1) THEN
        RAISE EXCEPTION 'Guardian name+phone appears with conflicting emails';
    END IF;
    IF EXISTS (SELECT 1 FROM import_session c
                WHERE c.rescheduled_from_starts_at IS NOT NULL
                  AND (SELECT count(*) FROM import_session p
                        WHERE p.student_name = c.student_name AND p.tutor = c.tutor
                          AND p.subject = c.subject AND p.session_id <> c.session_id
                          AND p.starts_at = c.rescheduled_from_starts_at) <> 1) THEN
        RAISE EXCEPTION 'A rescheduled_from value does not resolve to exactly one imported session';
    END IF;
    IF EXISTS (SELECT 1 FROM import_session GROUP BY student_name HAVING min(csv_rate) <> max(csv_rate)) THEN
        RAISE EXCEPTION 'A student has more than one hourly_rate_ghs value in sessions.csv';
    END IF;
    IF EXISTS (SELECT 1 FROM staging_rate_changes r
                WHERE NOT EXISTS (SELECT 1 FROM import_session i
                                   WHERE i.student_name = btrim(r.student_name)
                                     AND i.csv_rate = r.new_rate_ghs::numeric)) THEN
        RAISE EXCEPTION 'A rate change does not match the student or current rate in sessions.csv';
    END IF;
END
$$;

UPDATE import_session c
   SET predecessor_id = p.session_id
  FROM import_session p
 WHERE c.rescheduled_from_starts_at IS NOT NULL
   AND p.student_name = c.student_name AND p.tutor = c.tutor AND p.subject = c.subject
   AND p.session_id <> c.session_id
   AND p.starts_at = c.rescheduled_from_starts_at;

CREATE TEMP TABLE import_rate ON COMMIT DROP AS
SELECT btrim(student_name) AS student_name, old_rate_ghs::numeric(8,2) AS hourly_rate_ghs,
       DATE '2025-02-01' AS effective_from, NULL::text AS recorded_by_name
  FROM staging_rate_changes WHERE import_status = 'PENDING'
UNION ALL
SELECT student_name, min(csv_rate), DATE '2025-02-01', NULL
  FROM import_session
 WHERE student_name NOT IN (SELECT btrim(student_name) FROM staging_rate_changes WHERE import_status = 'PENDING')
 GROUP BY student_name
UNION ALL
SELECT btrim(student_name), new_rate_ghs::numeric(8,2), effective_from::date, NULLIF(btrim(changed_by), '')
  FROM staging_rate_changes WHERE import_status = 'PENDING';

INSERT INTO guardian (full_name, phone, email)
SELECT DISTINCT guardian_name, guardian_phone, guardian_email
  FROM import_session
 ORDER BY guardian_name;

INSERT INTO student (guardian_id, full_name)
SELECT DISTINCT g.guardian_id, i.student_name
  FROM import_session i
  JOIN guardian g ON g.full_name = i.guardian_name AND g.phone = i.guardian_phone
 ORDER BY i.student_name;

INSERT INTO tutor (full_name)
SELECT btrim(tutor) FROM staging_tutors WHERE import_status = 'PENDING' ORDER BY source_row;

INSERT INTO subject (name)
SELECT name FROM (
    SELECT btrim(p.name) AS name
      FROM staging_tutors st
      CROSS JOIN LATERAL string_to_table(st.subjects, ';') AS p(name)
     WHERE st.import_status = 'PENDING'
    UNION
    SELECT subject FROM import_session
) x
WHERE name <> ''
ORDER BY name;

INSERT INTO tutor_subject (tutor_id, subject_id)
SELECT DISTINCT t.tutor_id, sub.subject_id
  FROM staging_tutors st
  CROSS JOIN LATERAL string_to_table(st.subjects, ';') AS p(name)
  JOIN tutor t ON t.full_name = btrim(st.tutor)
  JOIN subject sub ON sub.name = btrim(p.name)
 WHERE st.import_status = 'PENDING';

INSERT INTO app_user (full_name)
SELECT DISTINCT recorded_by_name FROM import_rate WHERE recorded_by_name IS NOT NULL;

INSERT INTO student_rate (student_id, hourly_rate_ghs, effective_from, recorded_at, recorded_by)
SELECT s.student_id, r.hourly_rate_ghs, r.effective_from, NULL, u.user_id
  FROM import_rate r
  JOIN student s ON s.full_name = r.student_name
  LEFT JOIN app_user u ON u.full_name = r.recorded_by_name
 ORDER BY s.student_id, r.effective_from;

INSERT INTO session (session_id, tutor_id, subject_id, session_type, starts_at, ends_at, status,
                     rescheduled_from_session_id)
SELECT i.session_id, t.tutor_id, sub.subject_id, 'ONE_TO_ONE', i.starts_at, i.ends_at, i.csv_status,
       i.predecessor_id
  FROM import_session i
  JOIN tutor t ON t.full_name = i.tutor
  JOIN subject sub ON sub.name = i.subject
 ORDER BY i.session_id;

SELECT setval(pg_get_serial_sequence('session', 'session_id'), (SELECT max(session_id) FROM session));

INSERT INTO session_student (session_id, student_id, attendance_status, charged_hourly_rate_ghs)
SELECT i.session_id, st.student_id, i.attendance_status,
       CASE WHEN i.attendance_status = 'ATTENDED' THEN
            (SELECT r.hourly_rate_ghs
               FROM student_rate r
              WHERE r.student_id = st.student_id
                AND r.effective_from <= (i.starts_at AT TIME ZONE 'Africa/Accra')::date
              ORDER BY r.effective_from DESC, r.recorded_at DESC NULLS LAST
              LIMIT 1)
       END
  FROM import_session i
  JOIN student st ON st.full_name = i.student_name
 ORDER BY i.session_id;

INSERT INTO progress_note (session_id, note_body, created_at)
SELECT session_id, note, NULL FROM import_session WHERE note IS NOT NULL ORDER BY session_id;

UPDATE staging_sessions s
   SET import_status = 'LOADED'
  FROM import_session i
 WHERE s.source_row = i.source_row AND s.import_status = 'PENDING';
UPDATE staging_rate_changes SET import_status = 'LOADED' WHERE import_status = 'PENDING';
UPDATE staging_tutors SET import_status = 'LOADED' WHERE import_status = 'PENDING';

SET CONSTRAINTS ALL IMMEDIATE;

DO $$
BEGIN
    ASSERT (SELECT count(*) FROM session) = (SELECT count(*) FROM import_session)
       AND (SELECT count(*) FROM session) = 39,
        'session count does not match the 39 pending staging sessions';
    ASSERT NOT EXISTS (SELECT 1 FROM session WHERE session_id IN (39, 40)),
        'held sessions 39/40 were imported';
    ASSERT (SELECT count(*) FROM session_student) = (SELECT count(*) FROM session),
        'every session must have exactly one participant';
    ASSERT NOT EXISTS (
        SELECT 1
          FROM (SELECT status, count(*) AS n FROM session GROUP BY status) a
          FULL JOIN (SELECT csv_status, count(*) AS n FROM import_session GROUP BY csv_status) b
            ON a.status = b.csv_status
         WHERE a.n IS DISTINCT FROM b.n),
        'status counts differ between session and staging';
    ASSERT (SELECT count(*) FROM guardian) = (SELECT count(DISTINCT (guardian_name, guardian_phone)) FROM import_session)
       AND (SELECT count(*) FROM student) = (SELECT count(DISTINCT student_name) FROM import_session),
        'guardian/student counts differ from staging';
    ASSERT (SELECT count(*) FROM tutor) = 4, 'tutor count differs from staging_tutors';
    ASSERT (SELECT count(*) FROM student_rate) = (SELECT count(*) FROM import_rate)
       AND NOT EXISTS (SELECT 1 FROM student_rate WHERE recorded_at IS NOT NULL),
        'student_rate counts or NULL recorded_at check failed';
    ASSERT (SELECT count(*) FROM progress_note) = (SELECT count(*) FROM import_session WHERE note IS NOT NULL)
       AND NOT EXISTS (SELECT 1 FROM progress_note WHERE created_at IS NOT NULL),
        'progress_note counts or NULL created_at check failed';
    ASSERT (SELECT count(*) FROM session_change) = 0, 'no audit rows may be invented';
    ASSERT NOT EXISTS (SELECT 1 FROM session_student
                        WHERE attendance_status = 'ATTENDED' AND charged_hourly_rate_ghs IS NULL),
        'attended student without a charged rate';
    ASSERT (SELECT count(*) FROM session_student WHERE attendance_status = 'ATTENDED')
         = (SELECT count(*) FROM session WHERE status = 'COMPLETED'),
        'attended count differs from completed sessions';
    ASSERT (SELECT rescheduled_from_session_id FROM session WHERE session_id = 36) IS NULL
       AND (SELECT rescheduled_from_session_id FROM session WHERE session_id = 37) = 36
       AND (SELECT rescheduled_from_session_id FROM session WHERE session_id = 38) = 37,
        'rescheduling chain 36 -> 37 -> 38 is wrong';
    ASSERT (SELECT count(*) FROM staging_sessions WHERE import_status = 'HELD') = 2
       AND (SELECT count(*) FROM staging_sessions WHERE import_status = 'LOADED') = 39
       AND NOT EXISTS (SELECT 1 FROM staging_sessions WHERE import_status = 'PENDING'),
        'staging statuses are wrong after import';
END
$$;

COMMIT;

SELECT 'guardian' AS table_name, count(*) FROM guardian
UNION ALL SELECT 'student', count(*) FROM student
UNION ALL SELECT 'tutor', count(*) FROM tutor
UNION ALL SELECT 'subject', count(*) FROM subject
UNION ALL SELECT 'tutor_subject', count(*) FROM tutor_subject
UNION ALL SELECT 'app_user', count(*) FROM app_user
UNION ALL SELECT 'student_rate', count(*) FROM student_rate
UNION ALL SELECT 'session', count(*) FROM session
UNION ALL SELECT 'session_student', count(*) FROM session_student
UNION ALL SELECT 'progress_note', count(*) FROM progress_note
UNION ALL SELECT 'session_change', count(*) FROM session_change;

SELECT import_status, count(*) FROM staging_sessions GROUP BY import_status ORDER BY import_status;

SELECT session_id, status, rescheduled_from_session_id FROM session WHERE session_id IN (36, 37, 38) ORDER BY session_id;

SELECT s.full_name, r.hourly_rate_ghs, r.effective_from, r.recorded_at, u.full_name AS recorded_by
  FROM student_rate r
  JOIN student s USING (student_id)
  LEFT JOIN app_user u ON u.user_id = r.recorded_by
 ORDER BY s.full_name, r.effective_from;

SELECT st.session_id, s.student_name, s.scheduled_for, s.hourly_rate_ghs AS csv_rate,
       ss.charged_hourly_rate_ghs AS charged_rate
  FROM staging_sessions st
  JOIN session_student ss ON ss.session_id = st.session_id::bigint
  JOIN staging_sessions s ON s.source_row = st.source_row
 WHERE st.import_status = 'LOADED'
   AND ss.charged_hourly_rate_ghs <> st.hourly_rate_ghs::numeric
 ORDER BY st.session_id;

SELECT t.full_name AS tutor, count(s.session_id) AS sessions
  FROM tutor t LEFT JOIN session s USING (tutor_id)
 GROUP BY t.full_name ORDER BY t.full_name;

SELECT count(*) AS held_sessions_in_canonical FROM session WHERE session_id IN (39, 40);