package com.brightpath.tutoring.dao;

import com.brightpath.tutoring.model.Tutor;

import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import java.util.Optional;

/**
 * PostgreSQL implementation of {@link TutorDao}.
 * The caller owns the connection, including commit, rollback and closing it.
 * After a failed statement PostgreSQL aborts the current transaction, so the caller
 * must roll back (or roll back to a savepoint) before using the connection again.
 */
public class JdbcTutorDao implements TutorDao {

    private static final String INSERT =
            "INSERT INTO tutor (full_name) VALUES (?) RETURNING tutor_id";
    private static final String SELECT_BY_ID =
            "SELECT tutor_id, full_name FROM tutor WHERE tutor_id = ?";
    private static final String SELECT_ALL =
            "SELECT tutor_id, full_name FROM tutor ORDER BY tutor_id";
    private static final String UPDATE =
            "UPDATE tutor SET full_name = ? WHERE tutor_id = ?";
    private static final String DELETE =
            "DELETE FROM tutor WHERE tutor_id = ?";

    private final Connection connection;

    public JdbcTutorDao(Connection connection) {
        this.connection = Objects.requireNonNull(connection, "connection");
    }

    @Override
    public Tutor create(Tutor tutor) {
        Objects.requireNonNull(tutor, "tutor");
        if (tutor.tutorId() != null) {
            throw new IllegalArgumentException("A new tutor must not have an id yet");
        }
        try (PreparedStatement ps = connection.prepareStatement(INSERT)) {
            ps.setString(1, tutor.fullName());
            try (ResultSet rs = ps.executeQuery()) {
                if (!rs.next()) {
                    throw new DataAccessException("Create tutor returned no generated id");
                }
                return new Tutor(rs.getLong("tutor_id"), tutor.fullName());
            }
        } catch (SQLException e) {
            throw new DataAccessException("Create tutor failed", e);
        }
    }

    @Override
    public Optional<Tutor> findById(long tutorId) {
        try (PreparedStatement ps = connection.prepareStatement(SELECT_BY_ID)) {
            ps.setLong(1, tutorId);
            try (ResultSet rs = ps.executeQuery()) {
                return rs.next() ? Optional.of(mapRow(rs)) : Optional.empty();
            }
        } catch (SQLException e) {
            throw new DataAccessException("Find tutor " + tutorId + " failed", e);
        }
    }

    @Override
    public List<Tutor> findAll() {
        try (PreparedStatement ps = connection.prepareStatement(SELECT_ALL);
             ResultSet rs = ps.executeQuery()) {
            List<Tutor> tutors = new ArrayList<>();
            while (rs.next()) {
                tutors.add(mapRow(rs));
            }
            return tutors;
        } catch (SQLException e) {
            throw new DataAccessException("List tutors failed", e);
        }
    }

    @Override
    public boolean update(Tutor tutor) {
        Objects.requireNonNull(tutor, "tutor");
        if (tutor.tutorId() == null) {
            throw new IllegalArgumentException("Cannot update a tutor without an id");
        }
        try (PreparedStatement ps = connection.prepareStatement(UPDATE)) {
            ps.setString(1, tutor.fullName());
            ps.setLong(2, tutor.tutorId());
            return ps.executeUpdate() > 0;
        } catch (SQLException e) {
            throw new DataAccessException("Update tutor " + tutor.tutorId() + " failed", e);
        }
    }

    @Override
    public boolean delete(long tutorId) {
        try (PreparedStatement ps = connection.prepareStatement(DELETE)) {
            ps.setLong(1, tutorId);
            return ps.executeUpdate() > 0;
        } catch (SQLException e) {
            throw new DataAccessException("Delete tutor " + tutorId + " failed", e);
        }
    }

    private static Tutor mapRow(ResultSet rs) throws SQLException {
        return new Tutor(rs.getLong("tutor_id"), rs.getString("full_name"));
    }
}
