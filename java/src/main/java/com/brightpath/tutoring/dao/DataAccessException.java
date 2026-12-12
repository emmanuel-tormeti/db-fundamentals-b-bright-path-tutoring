package com.brightpath.tutoring.dao;

import java.sql.SQLException;

/**
 * Unchecked wrapper for a database failure. The original SQLException is kept as the cause.
 */
public class DataAccessException extends RuntimeException {

    private static final String FOREIGN_KEY_VIOLATION = "23503";

    private final String sqlState;

    /**
     * For failures with no SQLException behind them, such as an insert that returned no generated id.
     * {@link #getSqlState()} is null for these.
     */
    public DataAccessException(String message) {
        super(message);
        this.sqlState = null;
    }

    public DataAccessException(String operation, SQLException cause) {
        super(operation + " failed [SQLState: " + cause.getSQLState() + "]", cause);
        this.sqlState = cause.getSQLState();
    }

    /** The SQLSTATE of the failure, or null if the exception was not caused by an SQLException or the driver reported none. */
    public String getSqlState() {
        return sqlState;
    }

    /** True if the database rejected the operation because of a foreign-key constraint. */
    public boolean isForeignKeyViolation() {
        return FOREIGN_KEY_VIOLATION.equals(sqlState);
    }
}
