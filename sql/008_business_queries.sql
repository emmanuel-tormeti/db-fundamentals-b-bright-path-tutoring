-- Bright Path Tutoring Centre: business queries (read-only).
-- Month filters use February 2025 in Africa/Accra time.
-- Q1 and Q2 are PROVISIONAL: sessions 39 and 40 are held in staging and absent here.

-- Q1 (PROVISIONAL): completed sessions per tutor, February 2025.
-- LEFT JOIN with the filters in the ON clause keeps tutors with zero sessions (Ms Owusu).
-- Sessions 39 and 40 (Mr Adjei, Maths, 2025-02-25 13:00) are held in staging over an
-- unresolved double-booking and are not in this count; Mr Adjei's figure may change
-- once management resolves them.
SELECT t.full_name AS tutor,
       count(s.session_id) AS completed_sessions,
       'PROVISIONAL: sessions 39/40 held' AS data_status
  FROM tutor t
  LEFT JOIN session s
         ON s.tutor_id = t.tutor_id
        AND s.status = 'COMPLETED'
        AND s.starts_at >= TIMESTAMP '2025-02-01' AT TIME ZONE 'Africa/Accra'
        AND s.starts_at <  TIMESTAMP '2025-03-01' AT TIME ZONE 'Africa/Accra'
 GROUP BY t.tutor_id, t.full_name
 ORDER BY completed_sessions DESC, t.full_name;

-- Q2 (PROVISIONAL): revenue by subject, February 2025 completed sessions.
-- Revenue = charged_hourly_rate_ghs x session hours for attended students. The charge
-- snapshot was set at import from the rate in force on the session date, so it is a
-- historical rate, not today's. Subjects with no revenue still appear (as 0).
-- Excludes held sessions 39/40 (Maths): totals may change once they are resolved.
SELECT sub.name AS subject,
       count(ss.session_id) AS billed_attendances,
       COALESCE(round(sum(ss.charged_hourly_rate_ghs
                          * extract(epoch FROM s.ends_at - s.starts_at) / 3600), 2), 0) AS revenue_ghs,
       'PROVISIONAL: sessions 39/40 held' AS data_status
  FROM subject sub
  LEFT JOIN session s
         ON s.subject_id = sub.subject_id
        AND s.status = 'COMPLETED'
        AND s.starts_at >= TIMESTAMP '2025-02-01' AT TIME ZONE 'Africa/Accra'
        AND s.starts_at <  TIMESTAMP '2025-03-01' AT TIME ZONE 'Africa/Accra'
  LEFT JOIN session_student ss
         ON ss.session_id = s.session_id
        AND ss.attendance_status = 'ATTENDED'
 GROUP BY sub.subject_id, sub.name
 ORDER BY revenue_ghs DESC, sub.name;

-- Q3: students with at least two cancelled or no-show sessions in February 2025.
-- Counts per-student attendance, not session status, so rescheduled sessions
-- (no attendance outcome) are not counted. Guardian contact is included for follow-up.
SELECT st.full_name AS student,
       g.full_name AS guardian,
       g.phone AS guardian_phone,
       count(*) FILTER (WHERE ss.attendance_status = 'CANCELLED') AS cancelled,
       count(*) FILTER (WHERE ss.attendance_status = 'NO_SHOW') AS no_show,
       count(*) AS total_issues
  FROM session_student ss
  JOIN session s ON s.session_id = ss.session_id
  JOIN student st ON st.student_id = ss.student_id
  JOIN guardian g ON g.guardian_id = st.guardian_id
 WHERE ss.attendance_status IN ('CANCELLED', 'NO_SHOW')
   AND s.starts_at >= TIMESTAMP '2025-02-01' AT TIME ZONE 'Africa/Accra'
   AND s.starts_at <  TIMESTAMP '2025-03-01' AT TIME ZONE 'Africa/Accra'
 GROUP BY st.student_id, st.full_name, g.guardian_id, g.full_name, g.phone
HAVING count(*) >= 2
 ORDER BY total_issues DESC, student;

-- Q4: full rescheduling history of Abena Osei's Science session that took place on
-- 2025-02-19. Finds the completed session, then follows rescheduled_from_session_id
-- back to the original booking; step 1 is the original.
WITH RECURSIVE final_session AS (
    SELECT s.session_id
      FROM session s
      JOIN subject sub ON sub.subject_id = s.subject_id
      JOIN session_student ss ON ss.session_id = s.session_id
      JOIN student st ON st.student_id = ss.student_id
     WHERE st.full_name = 'Abena Osei'
       AND sub.name = 'Science'
       AND s.status = 'COMPLETED'
       AND (s.starts_at AT TIME ZONE 'Africa/Accra')::date = DATE '2025-02-19'
), chain AS (
    SELECT s.session_id, s.rescheduled_from_session_id, 1 AS steps_back
      FROM session s
      JOIN final_session f ON f.session_id = s.session_id
    UNION ALL
    SELECT p.session_id, p.rescheduled_from_session_id, c.steps_back + 1
      FROM chain c
      JOIN session p ON p.session_id = c.rescheduled_from_session_id
)
SELECT row_number() OVER (ORDER BY c.steps_back DESC) AS step,
       s.session_id,
       t.full_name AS tutor,
       sub.name AS subject,
       s.starts_at AT TIME ZONE 'Africa/Accra' AS starts_at_accra,
       s.status,
       ss.attendance_status,
       ss.charged_hourly_rate_ghs
  FROM chain c
  JOIN session s ON s.session_id = c.session_id
  JOIN tutor t ON t.tutor_id = s.tutor_id
  JOIN subject sub ON sub.subject_id = s.subject_id
  LEFT JOIN session_student ss ON ss.session_id = s.session_id
 ORDER BY step;

-- Q5: a student's hourly rate on a given date (Kojo Mensah, 2025-02-10).
-- Takes the rate with the latest effective_from on or before the date; ties go to the
-- latest recorded_at, with a recorded row beating an imported (NULL) one. No row is
-- returned if the date is before the student's first rate.
WITH params AS (
    SELECT 'Kojo Mensah'::text AS student_name, DATE '2025-02-10' AS rate_date
)
SELECT s.full_name AS student,
       p.rate_date,
       r.hourly_rate_ghs,
       r.effective_from
  FROM params p
  JOIN student s ON s.full_name = p.student_name
  JOIN LATERAL (
        SELECT sr.hourly_rate_ghs, sr.effective_from
          FROM student_rate sr
         WHERE sr.student_id = s.student_id
           AND sr.effective_from <= p.rate_date
         ORDER BY sr.effective_from DESC, sr.recorded_at DESC NULLS LAST
         LIMIT 1
  ) r ON true;