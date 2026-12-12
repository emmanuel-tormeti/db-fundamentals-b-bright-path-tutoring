package com.brightpath.tutoring.dao;

import com.brightpath.tutoring.db.ConnectionFactory;
import com.brightpath.tutoring.db.DatabaseGuard;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.function.Executable;

import java.sql.Connection;
import java.sql.SQLException;
import java.sql.Savepoint;

import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

abstract class DaoTestSupport {

    static final long NON_EXISTENT_ID = -1L;

    Connection connection;

    @BeforeEach
    void openRollbackOnlyConnection() throws SQLException {
        ConnectionFactory factory = ConnectionFactory.fromEnvironment().forTestDatabase();
        connection = factory.newConnection();
        DatabaseGuard.requireTestDatabase(connection, factory);
        connection.setAutoCommit(false);
    }

    // A failed rollback throws here and fails the test; the connection is closed either way.
    @AfterEach
    void rollbackAndClose() throws SQLException {
        if (connection == null) {
            return;
        }
        try (Connection toClose = connection) {
            toClose.rollback();
        }
    }

    // PostgreSQL aborts the transaction after an error; the savepoint keeps it usable for later assertions.
    void assertForeignKeyViolation(Executable action) throws SQLException {
        Savepoint savepoint = connection.setSavepoint();
        DataAccessException failure = assertThrows(DataAccessException.class, action);
        assertTrue(failure.isForeignKeyViolation(),
                "expected a foreign-key violation but got SQLState " + failure.getSqlState());
        connection.rollback(savepoint);
        connection.releaseSavepoint(savepoint);
    }
}
