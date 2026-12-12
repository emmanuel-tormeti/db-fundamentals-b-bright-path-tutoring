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
- Java 17+
- JDBC and Maven
- JUnit 6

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

Apply the SQL files in order:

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

The Java demo and integration tests use the dedicated test database, not the main database.

## Backup and recovery

Create a timestamped PostgreSQL backup:

```bash
scripts/backup_database.sh
```

Verify a backup by restoring it into a temporary database:

```bash
scripts/verify_backup.sh backups/<backup-file>.dump
```

Backups include SHA-256 checksums and use a default seven-day retention period. Override the retention period with `BACKUP_RETENTION_DAYS`.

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