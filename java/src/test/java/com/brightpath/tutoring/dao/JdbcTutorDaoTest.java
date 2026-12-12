package com.brightpath.tutoring.dao;

import com.brightpath.tutoring.model.Tutor;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.List;
import java.util.Optional;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

class JdbcTutorDaoTest extends DaoTestSupport {

    private static final String INSERT_SUBJECT_SQL = "INSERT INTO subject (name) VALUES (?) RETURNING subject_id";
    private static final String INSERT_CANCELLED_SESSION_SQL =
            "INSERT INTO session (tutor_id, subject_id, session_type, starts_at, ends_at, status) "
                    + "VALUES (?, ?, 'ONE_TO_ONE', TIMESTAMPTZ '2031-01-01 10:00:00+00', "
                    + "TIMESTAMPTZ '2031-01-01 11:00:00+00', 'CANCELLED')";

    private TutorDao tutors;

    @BeforeEach
    void createDao() {
        tutors = new JdbcTutorDao(connection);
    }

    @Test
    void createReturnsTutorWithGeneratedId() {
        Tutor created = tutors.create(Tutor.unsaved("Mr Owusu"));

        assertNotNull(created.tutorId());
        assertEquals("Mr Owusu", created.fullName());
        assertEquals(Optional.of(created), tutors.findById(created.tutorId()));
    }

    @Test
    void findByIdReturnsExistingTutor() {
        Tutor created = tutors.create(Tutor.unsaved("Ms Adjei"));

        assertEquals(Optional.of(created), tutors.findById(created.tutorId()));
    }

    @Test
    void findByIdReturnsEmptyForNonexistentId() {
        assertTrue(tutors.findById(NON_EXISTENT_ID).isEmpty());
    }

    @Test
    void findAllReturnsTutorsOrderedById() {
        Tutor first = tutors.create(Tutor.unsaved("First Tutor"));
        Tutor second = tutors.create(Tutor.unsaved("Second Tutor"));

        List<Tutor> all = tutors.findAll();

        assertTrue(all.contains(first));
        assertTrue(all.contains(second));
        assertTrue(all.indexOf(first) < all.indexOf(second));
    }

    @Test
    void updateChangesName() {
        Tutor created = tutors.create(Tutor.unsaved("Before"));
        Tutor changed = new Tutor(created.tutorId(), "After");

        assertTrue(tutors.update(changed));
        assertEquals(Optional.of(changed), tutors.findById(created.tutorId()));
    }

    @Test
    void updateReturnsFalseForNonexistentTutor() {
        assertFalse(tutors.update(new Tutor(NON_EXISTENT_ID, "Nobody")));
    }

    @Test
    void deleteRemovesExistingTutor() {
        Tutor created = tutors.create(Tutor.unsaved("To Delete"));

        assertTrue(tutors.delete(created.tutorId()));
        assertTrue(tutors.findById(created.tutorId()).isEmpty());
    }

    @Test
    void deleteReturnsFalseForNonexistentTutor() {
        assertFalse(tutors.delete(NON_EXISTENT_ID));
    }

    @Test
    void deleteIsRejectedWhileTutorHasSessions() throws SQLException {
        Tutor created = tutors.create(Tutor.unsaved("Has A Session"));
        long subjectId = insertSubject("Test Subject");
        insertCancelledSession(created.tutorId(), subjectId);

        assertForeignKeyViolation(() -> tutors.delete(created.tutorId()));
        assertEquals(Optional.of(created), tutors.findById(created.tutorId()));
    }

    private long insertSubject(String name) throws SQLException {
        try (PreparedStatement ps = connection.prepareStatement(INSERT_SUBJECT_SQL)) {
            ps.setString(1, name);
            try (ResultSet rs = ps.executeQuery()) {
                assertTrue(rs.next());
                return rs.getLong(1);
            }
        }
    }

    // The delete restriction does not depend on session status. CANCELLED is used because it needs no
    // participants here: deferred session validation only runs at commit, and the test never commits.
    private void insertCancelledSession(long tutorId, long subjectId) throws SQLException {
        try (PreparedStatement ps = connection.prepareStatement(INSERT_CANCELLED_SESSION_SQL)) {
            ps.setLong(1, tutorId);
            ps.setLong(2, subjectId);
            ps.executeUpdate();
        }
    }
}
