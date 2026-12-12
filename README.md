# Bright Path Tutoring Centre Database

A PostgreSQL database system for managing tutoring sessions, student attendance, tutor scheduling, rate history and reporting. Includes a Java JDBC data access layer and a database backup and recovery verification system.

## Features

- Normalised relational database with integrity constraints.
- Tutor and student double-booking prevention.
- Session rescheduling and historical change tracking.
- Student rate history and session charge tracking.
- Support for both individual and group sessions.
- SQL reporting queries.
- Java JDBC CRUD operations for students and tutors.
- PostgreSQL backup creation and recovery verification.

## Technology

- PostgreSQL 17
- Docker and Docker Compose
- Java 17+ (built with release 17 on JDK 21)
- JDBC (PostgreSQL JDBC driver 42.7.15) and Maven
- JUnit 6 (6.1.3, through the JUnit BOM)

## Getting started

### Prerequisites

- Docker with Docker Compose
- Java 17 or later
- Maven

### 1. Configure the environment

Clone the repository and enter the project directory.

```bash
cp .env.example .env
```

Update `.env` with your PostgreSQL database name, username and password.

### 2. Start PostgreSQL

```bash
docker compose up -d
```

The database container is named `bright-path-postgres` and is exposed on port `5433`.

### 3. Create the database schema

Apply the schema files in order. `001` to `006` create the schema and staging tables only; the data import (`007_import.sql`) and the business queries (`008_business_queries.sql`) are not part of this loop and are run later:

```bash
for f in sql/00[1-6]_*.sql; do
  docker exec -i bright-path-postgres \
    psql -U postgres -d bright_path_tutoring \
    -v ON_ERROR_STOP=1 < "$f"
done
```

### 4. Load and import the data

Load the supplied CSV records into the staging tables:

```bash
scripts/load_staging.sh
```

Import the validated records into the main database:

```bash
docker exec -i bright-path-postgres \
  psql -U postgres -d bright_path_tutoring \
  -v ON_ERROR_STOP=1 < sql/007_import.sql
```

### 5. Run the SQL reports

```bash
docker exec -i bright-path-postgres \
  psql -U postgres -d bright_path_tutoring \
  -v ON_ERROR_STOP=1 < sql/008_business_queries.sql
```

## Java JDBC data access layer

The Java project is located in `java/`.

Create the dedicated test database and apply its schema:

```bash
scripts/setup_test_database.sh
```

Run the integration tests:

```bash
cd java
mvn test
```

Run the demonstration:

```bash
mvn exec:java
```

The main class (`com.brightpath.tutoring.demo.DalDemo`) is configured in `java/pom.xml`, so no extra arguments are needed. The demo prints its progress to the console; this is demo output, not application logging.

The Java demo and integration tests use the dedicated test database, not the main database. `DatabaseGuard` checks that the connected database name ends in `_test` and differs from the main database. It protects against accidental misconfiguration only; it is not a security boundary.

Run Maven from inside the project. Connection settings are read from the environment first, then from the `.env` file, which is found by searching upward from the working directory for `compose.yaml` (or set `BRIGHT_PATH_ENV_FILE`).

## Backup and recovery

Create a timestamped PostgreSQL backup:

```bash
scripts/backup_database.sh
```

Verify a backup by restoring it into a temporary database:

```bash
scripts/verify_backup.sh backups/<backup-file>.dump
```

Backups include SHA-256 checksums. After each successful backup, backups older than 7 days are removed. Set a different period with `BACKUP_RETENTION_DAYS`, for example `BACKUP_RETENTION_DAYS=14 scripts/backup_database.sh`. Age comes from the timestamp in the file name. Only backups with a matching, valid checksum are deleted, and the newest valid backup is never deleted. Files with a missing or failing checksum are never deleted automatically; the script warns about them so they can be reviewed by hand.

### Restore

Restore into a new database, check it, and only then decide how to switch over. Choose a name that does not exist yet:

```bash
docker exec bright-path-postgres createdb -U postgres bright_path_tutoring_restored
docker cp backups/<backup-file>.dump bright-path-postgres:/tmp/restore.dump
docker exec bright-path-postgres pg_restore -U postgres -d bright_path_tutoring_restored --exit-on-error /tmp/restore.dump
docker exec bright-path-postgres rm -f /tmp/restore.dump
```

To replace the live database, stop anything using it and rename the old one (`ALTER DATABASE ... RENAME TO ...`) instead of dropping it.

### Recovery targets

These are targets for a small single-machine project, not measured guarantees.

| Measure | Target | Notes |
|---|---|---|
| RPO (data that could be lost) | Up to 24 hours | Equals the time since the last backup. No scheduler is configured, so this holds only if a backup is run at least daily. |
| RTO (time to be running again) | About 30 minutes | Mostly human steps. `scripts/verify_backup.sh` prints how long a full verification, including a restore, takes on this machine; use that figure to refine the target. |

Backups live on the same machine as the database, so they do not protect against loss of that machine. Copy them elsewhere for real protection.

## Additional Improvement: Backup and Recovery Verification

Implemented an automated PostgreSQL backup and recovery verification system to protect Bright Path Tutoring Centre's records.

The system:
- Creates timestamped database backups.
- Verifies backup integrity using SHA-256 checksums.
- Tests recovery by restoring backups into temporary databases.
- Automatically removes expired backups based on a configurable retention period.

**Business value:** The centre depends on accurate student, tutor, attendance, session and payment-related records. Losing this information could disrupt daily operations and require manual reconstruction. Regular backups and tested recovery provide a way to restore the database if data is lost or corrupted.

## Project documentation

- [`MODEL.md`](MODEL.md) – ERDs, entity descriptions, business rules, ambiguity log and design rationale.
- [`sql/`](sql/) – Database schema, constraints, triggers, staging, imports and reporting queries.
- [`java/`](java/) – JDBC implementation, demonstration and integration tests.
- [`scripts/`](scripts/) – Database setup, data loading, backup and recovery scripts.
- [`data/`](data/) – Supplied source CSV datasets.
