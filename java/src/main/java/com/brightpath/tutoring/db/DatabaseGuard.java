package com.brightpath.tutoring.db;

import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.Objects;

// Protects against accidental misconfiguration only; it is not a security boundary.
public final class DatabaseGuard {

    private static final String TEST_SUFFIX = "_test";

    private DatabaseGuard() {
    }

    public static void requireTestDatabase(Connection connection, ConnectionFactory factory) {
        Objects.requireNonNull(connection, "connection");
        Objects.requireNonNull(factory, "factory");

        String actual = currentDatabase(connection);
        if (!actual.endsWith(TEST_SUFFIX)) {
            throw new IllegalStateException("Refusing to continue: connected database '" + actual
                    + "' is not a test database (its name must end in " + TEST_SUFFIX + ")");
        }
        if (actual.equals(factory.mainDatabase())) {
            throw new IllegalStateException("Refusing to continue: connected database '" + actual
                    + "' is the configured main database");
        }
    }

    // Asks the server, not the configuration, which database is connected.
    private static String currentDatabase(Connection connection) {
        try (PreparedStatement ps = connection.prepareStatement("SELECT current_database()");
             ResultSet rs = ps.executeQuery()) {
            if (rs.next()) {
                String name = rs.getString(1);
                if (name != null && !name.isBlank()) {
                    return name;
                }
            }
        } catch (SQLException e) {
            throw new IllegalStateException("Refusing to continue: could not verify which database is connected", e);
        }
        throw new IllegalStateException("Refusing to continue: could not verify which database is connected");
    }
}
