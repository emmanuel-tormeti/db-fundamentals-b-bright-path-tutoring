# Bright Path Tutoring Centre: Data Model

## 1. Purpose

This document records the conceptual and logical data models, their business rules and the ambiguities found

## 2. Business requirements

The database must:

- Never double-book a tutor, enforced by the database itself.
- Reconstruct a session's history, including reschedules and the rate that applied.
- Show who changed a session or rate, and when.
- Hold tutors' free-form progress notes (their storage location was left open).
- Support the coming group sessions alongside one-to-one sessions.

**Agreed addition beyond the brief:** never double-book a student.

It must answer the following, treating today as 2025-02-28:

1. Completed sessions per tutor in February, including tutors with none.
2. February revenue by subject for completed sessions, at the rate on each session's day.
3. Students with two or more cancelled or missed sessions in February.
4. The reschedule history and rate charged for Abena Osei's Science session held on 2025-02-19.
5. A student's rate on a given date.

## 3. Conceptual ERD

![Conceptual ERD](erd/conceptual-erd.png)

The conceptual model covers Guardian, Student, Tutor, Subject, Session, Progress Note, Rate, Change Record and Staff Member. Tutor to Subject and Student to Session are many-to-many. A session may replace an earlier session.

## 4. Logical ERD

![Logical ERD](erd/logical-erd.png)

The logical model resolves the many-to-many relationships through `tutor_subject` and `session_student`.

## 5. Entity descriptions and relationships

### Entities

A question mark means the attribute is nullable.

| Entity | Description | Attributes |
|---|---|---|
| `guardian` | Billing contact | `guardian_id` PK, `full_name`, `phone`, `email`? |
| `student` | Enrolled learner | `student_id` PK, `guardian_id` FK, `full_name` |
| `tutor` | Person who teaches | `tutor_id` PK, `full_name` |
| `subject` | Subject offered | `subject_id` PK, `name` (unique) |
| `tutor_subject` | Subjects listed for a tutor | `tutor_id` PK FK, `subject_id` PK FK |
| `app_user` | Person who records changes | `user_id` PK, `full_name` |
| `student_rate` | A student's rate from a date | `rate_id` PK, `student_id` FK, `hourly_rate_ghs`, `effective_from`, `recorded_at`?, `recorded_by`? FK |
| `session` | One booked slot | `session_id` PK, `tutor_id` FK, `subject_id` FK, `session_type`, `starts_at`, `ends_at`, `status`, `rescheduled_from_session_id`? FK (unique) |
| `session_student` | One student's participation | `session_id` PK FK, `student_id` PK FK, `attendance_status`?, `charged_hourly_rate_ghs`? |
| `progress_note` | Free-form note on a session | `note_id` PK, `session_id` FK, `note_body`, `created_at`? |
| `session_change` | Logged session or participation change | `change_id` PK, `session_id` FK, `student_id`? FK, `field_name`, `old_value`?, `new_value`?, `changed_by` FK, `changed_at` |

### Relationships

| Parent to child | Cardinality | Foreign key |
|---|---|---|
| `guardian` to `student` | 1 to 0..N | `student.guardian_id` |
| `tutor` to `tutor_subject` | 1 to 0..N | `tutor_subject.tutor_id` |
| `subject` to `tutor_subject` | 1 to 0..N | `tutor_subject.subject_id` |
| `student` to `student_rate` | 1 to 0..N | `student_rate.student_id` |
| `app_user` to `student_rate` | 0..1 to 0..N | `student_rate.recorded_by` |
| `tutor` to `session` | 1 to 0..N | `session.tutor_id` |
| `subject` to `session` | 1 to 0..N | `session.subject_id` |
| `session` to `session` | 0..1 to 0..1 | `session.rescheduled_from_session_id` |
| `session` to `session_student` | 1 to 1 (one-to-one) or 2..N (group) | `session_student.session_id` |
| `student` to `session_student` | 1 to 0..N | `session_student.student_id` |
| `session` to `progress_note` | 1 to 0..N | `progress_note.session_id` |
| `session` to `session_change` | 1 to 0..N | `session_change.session_id` |
| `session_student` to `session_change` | 0..1 to 0..N | `session_change.(session_id, student_id)` |
| `app_user` to `session_change` | 1 to 0..N | `session_change.changed_by` |

## 6. Important business rules and constraints

These are the intended rules. They have not yet been implemented or tested.

### Sessions and attendance

- A `ONE_TO_ONE` session has exactly one student. A `GROUP` session has at least two enrolled students, including any who cancelled.
- A new time or tutor creates a new session. The old one becomes `RESCHEDULED` and must have a replacement.
- Sessions and participation rows are never deleted, and participation keys never change.

| Session status | Attendance allowed | Required across the session |
|---|---|---|
| `SCHEDULED` | empty, `CANCELLED` | At least one empty |
| `COMPLETED` | `ATTENDED`, `NO_SHOW`, `CANCELLED` | At least one `ATTENDED` |
| `NO_SHOW` | `NO_SHOW`, `CANCELLED` | At least one `NO_SHOW` |
| `CANCELLED` | `CANCELLED` | All `CANCELLED` |
| `RESCHEDULED` | empty, `CANCELLED` | Nothing further |

### Double-booking

Overlap means each session starts before the other ends, so back-to-back sessions are allowed.

- **Tutor:** `SCHEDULED`, `COMPLETED` and `NO_SHOW` sessions hold the slot. Enforced by a PostgreSQL exclusion constraint.
- **Student:** only these status and attendance pairs block time: `SCHEDULED`/empty, `COMPLETED`/`ATTENDED`, `COMPLETED`/`NO_SHOW`, `NO_SHOW`/`NO_SHOW`. Enforced by a deferred constraint trigger.

### Concurrency

The deferred triggers for group size, attendance and student overlap:

- Require `READ COMMITTED` isolation and reject other levels.
- Lock the session row with `FOR NO KEY UPDATE`.
- For student overlap, then lock student rows with `FOR NO KEY UPDATE` in ascending `student_id` order, and check for clashes in a later, separate query.

Deadlocks remain possible across several sessions. The application should retry the whole transaction.

### Rates and charges

- Use the latest `effective_from` on or before the date. For ties, the latest `recorded_at` wins, and a recorded row beats an imported one.
- Conflicting imported rows with no recording time are unresolved. No rate is chosen and no charge can be set.
- Rate records are append-only. New rows must record who, and the database sets when.
- The charged rate is present only for `ATTENDED` students. A rate correction does not alter it.

### History and audit

- Every application insert or update of a session or participation is logged with actor and time.
- `session_change` is append-only. Student-specific changes must name a real participant.
- The application database role must not be able to truncate protected tables or disable triggers.

### Imports

- Imported records are a baseline, with no invented actors, times or change records.
- Structural rules stay on during import. Logging and new-rate requirements start immediately afterwards.
- A raw staging table keeps all CSV session rows. Sessions 39 and 40 are held there and not loaded. It is not part of the ERD.

## 7. Ambiguity log

**[UNKNOWN]** marks cases where the available information cannot establish the truth. The decision there is a working assumption or a deliberate gap.

**Most in need of review:** items 1, 5, 8 and 12, because they affect results or charges.

### A. Disputed and historical records

#### 1. Sessions 39 and 40 clash [UNKNOWN]
- **Unclear point:** Both put Mr Adjei in Maths on 2025-02-25 at 13:00, with different students (Adwoa, Kojo), and both are COMPLETED.
- **Decision:** Choose neither. Keep both in raw staging data until management resolves it.
- **Reasoning:** Nothing shows which is wrong, and loading both would break the double-booking rule.
- **Impact:**
  - Both records are excluded from Mr Adjei's February count. The actual count cannot be established until management resolves the conflict.
  - Their combined GH₵150 is excluded from provisional Maths revenue. Actual revenue cannot be established until the conflict is resolved.
  - Results for questions 1 and 2 are provisional.

#### 2. Are sessions 36, 37 and 38 one rescheduled lesson?
- **Unclear point:** The rows are linked by old date and time, not by session ID.
- **Decision:** Treat them as a chain: 12 Feb, then 13 Feb, then 19 Feb. Keep all three IDs.
- **Reasoning:** Student, tutor and subject match, and each old time matches the previous row.
- **Impact:** If wrong, the history given for question 4 is wrong.

#### 3. History of imported records [UNKNOWN]
- **Unclear point:** The data does not say who created, moved or cancelled sessions, when, or why.
- **Decision:** Treat imports as a baseline. Invent no actors, times or change records.
- **Reasoning:** Made-up audit data would be misleading in a dispute.
- **Impact:** Imported reschedules can be traced, but not attributed or explained.

#### 4. What must the audit trail capture?
- **Unclear point:** The manager wants who and when for rate and session changes. Reasons, requesters and other records are not mentioned.
- **Decision:** Log new session and participation changes, and keep rate records append-only. No reason or requester field, and no audit of contact details.
- **Reasoning:** This covers the stated requirement.
- **Impact:** We can show who recorded a reschedule, but not whether the family or tutor asked for it. The recorded actor is only as reliable as what the application supplies.

### B. Rates and billing

#### 5. Which rate applies to a rescheduled session?
- **Unclear point:** A rate can change between the original date and the date the lesson happens.
- **Decision:** Use the rate on the day it takes place, and keep a copy of the rate charged.
- **Reasoning:** Question 2 asks for the rate that applied on the day of each session.
- **Impact:** Abena's lesson moved from 12 Feb (rate 50) to 19 Feb (rate 60) is charged at 60. A booking-date policy would give 50.

#### 6. Rates before and without a logged change [UNKNOWN]
- **Unclear point:** Start dates of earlier rates are not given. Five students have no logged change.
- **Decision:** Start earlier rates on 2025-02-01. For students with no change, apply the CSV rate to all of February.
- **Reasoning:** It covers the data period using the only values supplied.
- **Impact:** An unlogged change would make some imported charges wrong. No rate is available before February.

#### 7. Rate corrections and conflicts
- **Unclear point:** No rule is given for two rates with the same effective date. Imported entries have no recording time.
- **Decision:** A recorded correction beats an imported row, and the latest recording wins. Conflicting imported rows with no time stay unresolved.
- **Reasoning:** Order cannot be guessed. Old rows must be preserved.
- **Impact:** An unresolved rate blocks charging. A correction does not change past charges automatically. The supplied data has no such conflict.

#### 8. What is billed?
- **Unclear point:** The brief does not say whether no-shows or late cancellations are charged, or how other session lengths are priced.
- **Decision:** Charge only students who attended, as hourly rate × duration.
- **Reasoning:** Question 2 defines revenue from completed sessions. All supplied sessions last 60 minutes.
- **Impact:** A fee or minimum-charge policy would change bills.

#### 9. Are invoices or payments needed?
- **Unclear point:** Sessions are "billed to the family", but no invoice or payment data exists.
- **Decision:** Store the rate charged per student, and no invoices or payments.
- **Reasoning:** This is enough to explain a session charge.
- **Impact:** We cannot reproduce an issued invoice or show whether it was paid. "Revenue" means charges, not money received.

### C. People

#### 10. How many guardians can a student have?
- **Unclear point:** "Family" is not defined. The CSV shows one guardian per student.
- **Decision:** One billing guardian per student.
- **Reasoning:** It matches the data without extra structure.
- **Impact:** Separated parents or split billing would need a many-to-many relationship.

#### 11. Is the same name or email the same person? [UNKNOWN]
- **Unclear point:** CSV rows have no person IDs. "Mr Tetteh" is both a tutor and a guardian, and one email appears in two letter cases.
- **Decision:** Match students by name across files, ignore email case, and keep tutor and guardian records separate.
- **Reasoning:** The sample is consistent with this, and nothing shows the two Mr Tettehs are one person.
- **Impact:** Without stable source identifiers, matching by name may incorrectly merge two different students with identical names. A tutor who is also a parent would be stored twice.

### D. Scheduling and attendance

#### 12. Is the tutor subject list a restriction? [UNKNOWN]
- **Unclear point:** 18 of 41 sessions use a subject not listed for that tutor.
- **Decision:** Keep the list for information, but do not enforce it on bookings.
- **Reasoning:** We cannot tell whether the list is incomplete or the bookings are wrong.
- **Impact:** If it is a restriction, ineligible bookings are currently possible.

#### 13. What is "the same slot"?
- **Unclear point:** It could mean the same start time or any overlap.
- **Decision:** Any overlap for a tutor. Back-to-back is allowed. Cancelled and rescheduled sessions free the slot.
- **Reasoning:** Matching start times alone would allow 16:00 and 16:30 bookings together.
- **Impact:** No travel or break time is protected.

#### 14. Can a student be double-booked?
- **Unclear point:** The brief's stated rule covers tutors only.
- **Decision:** Agreed additional rule: a student cannot be in overlapping sessions, with the same or different tutors. Cancelled and rescheduled participation does not block.
- **Reasoning:** A student cannot attend two sessions at once.
- **Impact:** Overlapping bookings are rejected, including a whole group booking if one student clashes. A genuine exception would need a rule change.

#### 15. Attendance and session outcome
- **Unclear point:** The CSV has one status per row, which does not work for groups. It does not say who cancelled, or whether a no-show means the student was absent.
- **Decision:** Keep session status and student attendance separate. COMPLETED allows some absentees; NO_SHOW means nobody attended. No-show means student absence.
- **Reasoning:** Students in one group can have different outcomes.
- **Impact:** Question 3 counts all cancellations, including any made by the centre or tutor. Tutor absence is not distinguished.

#### 16. How do group sessions work?
- **Unclear point:** Size, pricing and cancellation rules are not given.
- **Decision:** One tutor, subject and time; at least two enrolled students; no maximum. Each student pays their own rate.
- **Reasoning:** The brief says one tutor teaches several students. No group price is supplied.
- **Impact:** A flat group price or size limit would need new rules. A group stays valid if enrolled students cancel.

#### 17. Time zone
- **Unclear point:** CSV times have no time zone.
- **Decision:** Read them as Africa/Accra.
- **Reasoning:** The centre's operating context is Ghana, so the supplied session times are interpreted as local centre time.
- **Impact:** If recorded elsewhere, times could be shifted.

### E. Progress notes

#### 18. Where should notes be stored?
- **Unclear point:** The manager is unsure whether they belong in the main database.
- **Decision:** Store them as free text in PostgreSQL.
- **Reasoning:** Text handles varying length, and one database keeps links and backups simple.
- **Impact:** Rich structure or advanced search may justify revisiting this.

#### 19. Who and what is a note about?
- **Unclear point:** Authorship, per-student reporting and edit history are not specified.
- **Decision:** Progress notes belong to a session. We assume the session tutor writes them, but the proposed model does not independently record the author's identity. Edits are not audited.
- **Reasoning:** The brief says tutors write notes after sessions but does not explicitly require author tracking, per-student reporting or edit history.
- **Impact:** We cannot independently establish who actually authored a note, particularly if a cover tutor writes it. There is no reliable per-student reporting, and a group note may mention several families' children.

## 8. Design rationale

### 8.1 Normalisation and data integrity

The relational model is designed around the principle of keeping each type of business information in its appropriate entity, following Third Normal Form (3NF).

- **Separate entities:** Guardians, students, tutors, subjects, sessions and staff users are stored separately. This avoids repeatedly storing the same descriptive information across multiple records.
- **Junction tables:** `tutor_subject` resolves the many-to-many relationship between tutors and subjects, while `session_student` resolves the many-to-many relationship between sessions and students.
- **Rate history:** `student_rate` stores rates as effective-dated records instead of overwriting a student's previous rate. This preserves historical information and allows the applicable rate to be determined for a particular date.
- **Session participation:** Attendance and the rate charged are stored in `session_student` because different students in the same group session may have different attendance outcomes and charges.
- **Separate history records:** `session_change` records changes independently of the current session and participation data. This preserves an audit trail without repeatedly adding historical versions of every session attribute to the main session table.

This structure reduces duplication and update anomalies. For example, changing a tutor's name does not require updating every session that tutor has taught.

### 8.2 Modelling sessions and group sessions

The `session` entity represents a scheduled teaching slot, including its tutor, subject, start time, end time and overall status.

The `session_student` junction table records the students participating in that slot. A one-to-one session has one participation record, while a group session has at least two.

This design supports group sessions without introducing a separate group-session table or duplicating scheduling information. Each student retains an individual attendance status and charged rate, allowing different outcomes and charges within the same session.

If group pricing, maximum group sizes or more complex cancellation policies are introduced later, additional business rules or attributes may be needed. The existing relationship structure does not need to be replaced.

### 8.3 Preserving rates and session history

Rates and session changes are treated as historical business records rather than information that can simply be overwritten.

A student's applicable rate is determined using the effective date and the recording information available. The actual charged rate is also retained against the student's session participation.

This distinction is important because a student's rate may change after a session has been booked. Keeping the charged rate means that a later rate correction does not silently change the amount attributed to an earlier attended session.

Rescheduling is represented by creating a replacement session and linking it to the previous session through `rescheduled_from_session_id`. This preserves the original booking and makes it possible to reconstruct the rescheduling chain.

### 8.4 Database-enforced business rules

Important integrity rules are enforced at the database level rather than relying only on application code.

For example, a PostgreSQL exclusion constraint prevents overlapping sessions for the same tutor. A deferred constraint trigger checks student scheduling conflicts and session participation rules.

This approach protects the data even when multiple application requests attempt to make conflicting bookings. It also ensures that the rules apply consistently regardless of which application process accesses the database.

### 8.5 Relational database versus document storage for progress notes

PostgreSQL is recommended for progress notes in this system.

Although notes are free-form text and may vary in length and content, that does not by itself require a document database. A relational `progress_note` table can store the note body as text and associate each note with its session through a foreign key.

Keeping notes in PostgreSQL provides several advantages:

- Notes remain linked to valid sessions through referential integrity.
- Session and note information can be retrieved together using SQL joins.
- Notes are included in the same database backup and recovery process.
- The system can store varying note lengths without requiring a fixed structure for the note body.

A document database could become useful if notes later require complex, independently evolving structured content or specialised document-oriented querying. Those requirements are not established by the current brief.

For the present system, a relational database provides the stronger fit because scheduling, attendance, billing and historical records depend heavily on relationships and transactional consistency, while progress notes can remain flexible text within that relational structure.
