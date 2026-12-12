package com.brightpath.tutoring.db;

import com.brightpath.tutoring.dao.DataAccessException;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.SQLException;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.Properties;
import java.util.regex.Pattern;

public final class ConnectionFactory {

    static final String COMPOSE_FILE_NAME = "compose.yaml";
    static final String ENV_FILE_NAME = ".env";

    static final String KEY_ENV_FILE = "BRIGHT_PATH_ENV_FILE";
    static final String KEY_DATABASE = "POSTGRES_DB";
    static final String KEY_USER = "POSTGRES_USER";
    static final String KEY_PASSWORD = "POSTGRES_PASSWORD";
    static final String KEY_HOST = "BRIGHT_PATH_DB_HOST";
    static final String KEY_PORT = "BRIGHT_PATH_DB_PORT";
    static final String KEY_TEST_DATABASE = "BRIGHT_PATH_TEST_DB";

    // The default port must match the host port published in compose.yaml.
    private static final String DEFAULT_HOST = "127.0.0.1";
    private static final int DEFAULT_PORT = 5433;
    private static final String DEFAULT_TEST_DATABASE = "bright_path_tutoring_test";

    private static final Pattern DATABASE_NAME = Pattern.compile("[A-Za-z0-9_]{1,63}");
    private static final Pattern HOST_NAME = Pattern.compile("[A-Za-z0-9]([A-Za-z0-9.-]{0,251}[A-Za-z0-9])?");
    private static final Pattern PORT_DIGITS = Pattern.compile("\\d{1,5}");

    private final String host;
    private final int port;
    private final String database;
    private final String mainDatabase;
    private final String testDatabase;
    private final String user;
    private final String password;

    private ConnectionFactory(String host, int port, String database, String mainDatabase,
                              String testDatabase, String user, String password) {
        this.host = host;
        this.port = port;
        this.database = database;
        this.mainDatabase = mainDatabase;
        this.testDatabase = testDatabase;
        this.user = user;
        this.password = password;
    }

    // .env is found by searching upward from the working directory for compose.yaml, so run from inside
    // the project; otherwise export the variables or set BRIGHT_PATH_ENV_FILE.
    public static ConnectionFactory fromEnvironment() {
        return load(System.getenv(), Path.of(System.getProperty("user.dir")));
    }

    static ConnectionFactory load(Map<String, String> environment, Path startDirectory) {
        Map<String, String> file = readEnvFile(environment, startDirectory);

        String mainDatabase = checkDatabaseName(required(environment, file, KEY_DATABASE), KEY_DATABASE);
        String user = required(environment, file, KEY_USER);
        String password = required(environment, file, KEY_PASSWORD);

        String host = setting(environment, file, KEY_HOST);
        host = host == null ? DEFAULT_HOST : host.trim();
        if (!HOST_NAME.matcher(host).matches()) {
            throw new IllegalStateException(KEY_HOST + " must be a host name or IPv4 address");
        }

        String rawPort = setting(environment, file, KEY_PORT);
        int port = rawPort == null ? DEFAULT_PORT : parsePort(rawPort);

        String rawTest = setting(environment, file, KEY_TEST_DATABASE);
        String testDatabase = checkDatabaseName(
                rawTest == null ? DEFAULT_TEST_DATABASE : rawTest.trim(), KEY_TEST_DATABASE);
        if (testDatabase.equals(mainDatabase)) {
            throw new IllegalStateException(KEY_TEST_DATABASE + " must not name the main database");
        }

        // Starts on the main database: "database" is where connections go, "mainDatabase" is the
        // configured main one that DatabaseGuard compares against.
        return new ConnectionFactory(host, port, mainDatabase, mainDatabase, testDatabase, user, password);
    }

    // Keeps the configured main database so DatabaseGuard can still compare against it.
    public ConnectionFactory withDatabase(String databaseName) {
        String checked = checkDatabaseName(databaseName, "database name");
        return new ConnectionFactory(host, port, checked, mainDatabase, testDatabase, user, password);
    }

    public ConnectionFactory forTestDatabase() {
        return withDatabase(testDatabase);
    }

    public String database() {
        return database;
    }

    public String mainDatabase() {
        return mainDatabase;
    }

    public Connection newConnection() {
        String url = "jdbc:postgresql://" + host + ":" + port + "/" + database;
        Properties properties = new Properties();
        properties.setProperty("user", user);
        properties.setProperty("password", password);
        try {
            return DriverManager.getConnection(url, properties);
        } catch (SQLException e) {
            throw new DataAccessException("Connecting to the database failed", e);
        }
    }

    @Override
    public String toString() {
        return "ConnectionFactory[database=" + database + "]";
    }

    private static Map<String, String> readEnvFile(Map<String, String> environment, Path startDirectory) {
        Path file;
        String override = environment.get(KEY_ENV_FILE);
        if (override != null && !override.isBlank()) {
            file = startDirectory.resolve(override.trim());
            if (!Files.isRegularFile(file) || !Files.isReadable(file)) {
                throw new IllegalStateException(KEY_ENV_FILE + " does not point to a readable file");
            }
        } else {
            Optional<Path> root = findRepositoryRoot(startDirectory);
            if (root.isEmpty()) {
                return Map.of();
            }
            file = root.get().resolve(ENV_FILE_NAME);
            if (!Files.isRegularFile(file)) {
                return Map.of();
            }
        }
        try {
            return parseEnvLines(Files.readAllLines(file, StandardCharsets.UTF_8));
        } catch (IOException e) {
            throw new IllegalStateException("The .env file could not be read as UTF-8 text", e);
        }
    }

    private static Optional<Path> findRepositoryRoot(Path startDirectory) {
        for (Path dir = startDirectory.toAbsolutePath().normalize(); dir != null; dir = dir.getParent()) {
            if (Files.isRegularFile(dir.resolve(COMPOSE_FILE_NAME))) {
                return Optional.of(dir);
            }
        }
        return Optional.empty();
    }

    // Plain KEY=VALUE lines only (no interpolation or inline comments); errors cite the line number, never its content.
    static Map<String, String> parseEnvLines(List<String> lines) {
        Map<String, String> values = new HashMap<>();
        for (int i = 0; i < lines.size(); i++) {
            String line = lines.get(i);
            if (i == 0 && line.startsWith("\uFEFF")) {
                line = line.substring(1);
            }
            line = line.strip();
            if (line.isEmpty() || line.startsWith("#")) {
                continue;
            }
            int equals = line.indexOf('=');
            if (equals <= 0) {
                throw new IllegalStateException("Line " + (i + 1) + " of the .env file is not in KEY=VALUE form");
            }
            String key = line.substring(0, equals).strip();
            String value = unquote(line.substring(equals + 1).strip());
            values.put(key, value);
        }
        return values;
    }

    private static String unquote(String value) {
        if (value.length() >= 2) {
            char first = value.charAt(0);
            char last = value.charAt(value.length() - 1);
            if ((first == '"' || first == '\'') && first == last) {
                return value.substring(1, value.length() - 1);
            }
        }
        return value;
    }

    // Blank values count as not set.
    private static String setting(Map<String, String> environment, Map<String, String> file, String key) {
        String fromEnvironment = environment.get(key);
        if (fromEnvironment != null && !fromEnvironment.isBlank()) {
            return fromEnvironment;
        }
        String fromFile = file.get(key);
        return fromFile != null && !fromFile.isBlank() ? fromFile : null;
    }

    private static String required(Map<String, String> environment, Map<String, String> file, String key) {
        String value = setting(environment, file, key);
        if (value == null) {
            throw new IllegalStateException(key + " is not set. Provide it as an environment variable or in the"
                    + " .env file in the repository root (the directory containing " + COMPOSE_FILE_NAME
                    + ", searched for upward from the working directory), or set " + KEY_ENV_FILE + ".");
        }
        return value;
    }

    private static int parsePort(String raw) {
        String trimmed = raw.trim();
        if (PORT_DIGITS.matcher(trimmed).matches()) {
            int port = Integer.parseInt(trimmed);
            if (port >= 1 && port <= 65535) {
                return port;
            }
        }
        throw new IllegalStateException(KEY_PORT + " must be a whole number between 1 and 65535");
    }

    private static String checkDatabaseName(String name, String label) {
        if (name == null || !DATABASE_NAME.matcher(name).matches()) {
            throw new IllegalStateException(label + " must be 1 to 63 letters, digits or underscores");
        }
        return name;
    }
}
