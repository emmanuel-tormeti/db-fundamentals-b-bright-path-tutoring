package com.brightpath.tutoring.dao;

import com.brightpath.tutoring.model.Student;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import java.math.BigDecimal;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.LocalDate;
import java.util.List;
import java.util.Optional;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

class JdbcStudentDaoTest extends DaoTestSupport {

    private static final BigDecimal TEST_HOURLY_RATE_GHS = new BigDecimal("50.00");
    private static final LocalDate TEST_RATE_EFFECTIVE_FROM = LocalDate.of(2025, 1, 1);

    private StudentDao students;
    private long guardianId;

    @BeforeEach
    void createDaoAndGuardian() throws SQLException {
        students = new JdbcStudentDao(connection);
        guardianId = insertGuardian();
    }

    @Test
    void createReturnsStudentWithGeneratedId() {
        Student created = students.create(Student.unsaved(guardianId, "Ama Mensah"));

        assertNotNull(created.studentId());
        assertEquals(guardianId, created.guardianId());
        assertEquals("Ama Mensah", created.fullName());
        assertEquals(Optional.of(created), students.findById(created.studentId()));
    }

    @Test
    void findByIdReturnsExistingStudent() {
        Student created = students.create(Student.unsaved(guardianId, "Kofi Boateng"));

        assertEquals(Optional.of(created), students.findById(created.studentId()));
    }

    @Test
    void findByIdReturnsEmptyForNonexistentId() {
        assertTrue(students.findById(NON_EXISTENT_ID).isEmpty());
    }

    @Test
    void findAllReturnsStudentsOrderedById() {
        Student first = students.create(Student.unsaved(guardianId, "First Student"));
        Student second = students.create(Student.unsaved(guardianId, "Second Student"));

        List<Student> all = students.findAll();

        assertTrue(all.contains(first));
        assertTrue(all.contains(second));
        assertTrue(all.indexOf(first) < all.indexOf(second));
    }

    @Test
    void updateChangesNameAndGuardian() throws SQLException {
        Student created = students.create(Student.unsaved(guardianId, "Before"));
        long otherGuardianId = insertGuardian();
        Student changed = new Student(created.studentId(), otherGuardianId, "After");

        assertTrue(students.update(changed));
        assertEquals(Optional.of(changed), students.findById(created.studentId()));
    }

    @Test
    void updateReturnsFalseForNonexistentStudent() {
        assertFalse(students.update(new Student(NON_EXISTENT_ID, guardianId, "Nobody")));
    }

    @Test
    void deleteRemovesExistingStudent() {
        Student created = students.create(Student.unsaved(guardianId, "To Delete"));

        assertTrue(students.delete(created.studentId()));
        assertTrue(students.findById(created.studentId()).isEmpty());
    }

    @Test
    void deleteReturnsFalseForNonexistentStudent() {
        assertFalse(students.delete(NON_EXISTENT_ID));
    }

    @Test
    void createRejectsNonexistentGuardian() throws SQLException {
        assertForeignKeyViolation(() -> students.create(Student.unsaved(NON_EXISTENT_ID, "No Guardian")));
    }

    @Test
    void deleteIsRejectedWhileStudentHasRates() throws SQLException {
        Student created = students.create(Student.unsaved(guardianId, "Has A Rate"));
        insertRate(created.studentId());

        assertForeignKeyViolation(() -> students.delete(created.studentId()));
        assertEquals(Optional.of(created), students.findById(created.studentId()));
    }

    private long insertGuardian() throws SQLException {
        try (PreparedStatement ps = connection.prepareStatement(
                "INSERT INTO guardian (full_name, phone) VALUES (?, ?) RETURNING guardian_id")) {
            ps.setString(1, "Test Guardian");
            ps.setString(2, "0000000000");
            try (ResultSet rs = ps.executeQuery()) {
                assertTrue(rs.next());
                return rs.getLong(1);
            }
        }
    }

    private void insertRate(long studentId) throws SQLException {
        try (PreparedStatement ps = connection.prepareStatement(
                "INSERT INTO student_rate (student_id, hourly_rate_ghs, effective_from) VALUES (?, ?, ?)")) {
            ps.setLong(1, studentId);
            ps.setBigDecimal(2, TEST_HOURLY_RATE_GHS);
            ps.setObject(3, TEST_RATE_EFFECTIVE_FROM);
            ps.executeUpdate();
        }
    }
}
