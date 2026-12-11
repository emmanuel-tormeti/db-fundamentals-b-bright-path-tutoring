package com.brightpath.tutoring.dao;

import com.brightpath.tutoring.model.Student;

import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import java.util.Optional;

/**
 * PostgreSQL implementation of {@link StudentDao}.
 * The caller owns the connection, including commit, rollback and closing it.
 * After a failed statement PostgreSQL aborts the current transaction, so the caller
 * must roll back (or roll back to a savepoint) before using the connection again.
 */
public class JdbcStudentDao implements StudentDao {

    private static final String INSERT =
            "INSERT INTO student (guardian_id, full_name) VALUES (?, ?) RETURNING student_id";
    private static final String SELECT_BY_ID =
            "SELECT student_id, guardian_id, full_name FROM student WHERE student_id = ?";
    private static final String SELECT_ALL =
            "SELECT student_id, guardian_id, full_name FROM student ORDER BY student_id";
    private static final String UPDATE =
            "UPDATE student SET guardian_id = ?, full_name = ? WHERE student_id = ?";
    private static final String DELETE =
            "DELETE FROM student WHERE student_id = ?";

    private final Connection connection;

    public JdbcStudentDao(Connection connection) {
        this.connection = Objects.requireNonNull(connection, "connection");
    }

    @Override
    public Student create(Student student) {
        Objects.requireNonNull(student, "student");
        if (student.studentId() != null) {
            throw new IllegalArgumentException("A new student must not have an id yet");
        }
        try (PreparedStatement ps = connection.prepareStatement(INSERT)) {
            ps.setLong(1, student.guardianId());
            ps.setString(2, student.fullName());
            try (ResultSet rs = ps.executeQuery()) {
                if (!rs.next()) {
                    throw new DataAccessException("Create student returned no generated id");
                }
                return new Student(rs.getLong("student_id"), student.guardianId(), student.fullName());
            }
        } catch (SQLException e) {
            throw new DataAccessException("Create student failed", e);
        }
    }

    @Override
    public Optional<Student> findById(long studentId) {
        try (PreparedStatement ps = connection.prepareStatement(SELECT_BY_ID)) {
            ps.setLong(1, studentId);
            try (ResultSet rs = ps.executeQuery()) {
                return rs.next() ? Optional.of(mapRow(rs)) : Optional.empty();
            }
        } catch (SQLException e) {
            throw new DataAccessException("Find student " + studentId + " failed", e);
        }
    }

    @Override
    public List<Student> findAll() {
        try (PreparedStatement ps = connection.prepareStatement(SELECT_ALL);
             ResultSet rs = ps.executeQuery()) {
            List<Student> students = new ArrayList<>();
            while (rs.next()) {
                students.add(mapRow(rs));
            }
            return students;
        } catch (SQLException e) {
            throw new DataAccessException("List students failed", e);
        }
    }

    @Override
    public boolean update(Student student) {
        Objects.requireNonNull(student, "student");
        if (student.studentId() == null) {
            throw new IllegalArgumentException("Cannot update a student without an id");
        }
        try (PreparedStatement ps = connection.prepareStatement(UPDATE)) {
            ps.setLong(1, student.guardianId());
            ps.setString(2, student.fullName());
            ps.setLong(3, student.studentId());
            return ps.executeUpdate() > 0;
        } catch (SQLException e) {
            throw new DataAccessException("Update student " + student.studentId() + " failed", e);
        }
    }

    @Override
    public boolean delete(long studentId) {
        try (PreparedStatement ps = connection.prepareStatement(DELETE)) {
            ps.setLong(1, studentId);
            return ps.executeUpdate() > 0;
        } catch (SQLException e) {
            throw new DataAccessException("Delete student " + studentId + " failed", e);
        }
    }

    private static Student mapRow(ResultSet rs) throws SQLException {
        return new Student(rs.getLong("student_id"), rs.getLong("guardian_id"), rs.getString("full_name"));
    }
}
