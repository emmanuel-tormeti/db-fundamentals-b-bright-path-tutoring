package com.brightpath.tutoring.demo;

import com.brightpath.tutoring.dao.DataAccessException;
import com.brightpath.tutoring.dao.JdbcStudentDao;
import com.brightpath.tutoring.dao.JdbcTutorDao;
import com.brightpath.tutoring.dao.StudentDao;
import com.brightpath.tutoring.dao.TutorDao;
import com.brightpath.tutoring.db.ConnectionFactory;
import com.brightpath.tutoring.db.DatabaseGuard;
import com.brightpath.tutoring.model.Student;
import com.brightpath.tutoring.model.Tutor;

import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Savepoint;
import java.util.List;

// Console output is this demo's interface; it is demo output, not application logging.
public final class DalDemo {

    // Identity ids are positive, so nothing with this id ever exists.
    private static final long NON_EXISTENT_ID = -1L;
    private static final String DEMO_GUARDIAN_NAME = "DAL Demo Guardian";

    private static final String INSERT_GUARDIAN_SQL =
            "INSERT INTO guardian (full_name, phone, email) VALUES (?, ?, ?) RETURNING guardian_id";
    private static final String COUNT_DEMO_GUARDIANS_SQL = "SELECT count(*) FROM guardian WHERE full_name = ?";

    private DalDemo() {
    }

    public static void main(String[] args) throws SQLException {
        ConnectionFactory factory = ConnectionFactory.fromEnvironment().forTestDatabase();
        try (Connection connection = factory.newConnection()) {
            DatabaseGuard.requireTestDatabase(connection, factory);
            System.out.println("Connected to test database '" + factory.database() + "'");
            connection.setAutoCommit(false);

            Throwable failure = null;
            try {
                runDemo(connection);
            } catch (SQLException | RuntimeException | Error e) {
                failure = e;
                throw e;
            } finally {
                rollback(connection, failure);
            }

            // Reached only after a successful demo and rollback, so no transaction is open and this commits nothing.
            // If this call throws, the rollback has already succeeded.
            connection.setAutoCommit(true);
            int leftover = countDemoGuardians(connection);
            check(leftover == 0, "rollback did not remove the demo guardian");
            System.out.println("\nRolled back. Demo guardians left in the database: " + leftover);
        }
    }

    // A rollback failure is attached to the original failure instead of replacing it.
    private static void rollback(Connection connection, Throwable failure) throws SQLException {
        try {
            connection.rollback();
        } catch (SQLException e) {
            if (failure == null) {
                throw e;
            }
            failure.addSuppressed(e);
        }
    }

    private static void runDemo(Connection connection) throws SQLException {
        StudentDao students = new JdbcStudentDao(connection);
        TutorDao tutors = new JdbcTutorDao(connection);
        long guardianId = insertDemoGuardian(connection);

        System.out.println("\n== Tutor ==");
        Tutor tutor = tutors.create(Tutor.unsaved("DAL Demo Tutor"));
        System.out.println("create            -> " + describeTutor(tutor));

        Tutor foundTutor = tutors.findById(tutor.tutorId()).orElseThrow();
        System.out.println("find by id        -> " + describeTutor(foundTutor));
        check(foundTutor.equals(tutor), "the tutor read back differs from the one created");
        System.out.println("find missing id   -> "
                + tutors.findById(NON_EXISTENT_ID).map(DalDemo::describeTutor).orElse("none"));

        List<Tutor> allTutors = tutors.findAll();
        System.out.println("list              -> " + allTutors.size() + " tutor(s), new one included: "
                + allTutors.contains(tutor));
        check(allTutors.contains(tutor), "findAll did not return the new tutor");

        Tutor renamedTutor = new Tutor(tutor.tutorId(), "DAL Demo Tutor (renamed)");
        check(tutors.update(renamedTutor), "update reported no row changed");
        System.out.println("update            -> "
                + describeTutor(tutors.findById(tutor.tutorId()).orElseThrow()));
        System.out.println("update missing id -> " + tutors.update(new Tutor(NON_EXISTENT_ID, "Nobody")));

        System.out.println("\n== Student ==");
        Student student = students.create(Student.unsaved(guardianId, "DAL Demo Student"));
        System.out.println("create            -> " + describeStudent(student));

        Student foundStudent = students.findById(student.studentId()).orElseThrow();
        System.out.println("find by id        -> " + describeStudent(foundStudent));
        check(foundStudent.equals(student), "the student read back differs from the one created");
        System.out.println("find missing id   -> "
                + students.findById(NON_EXISTENT_ID).map(DalDemo::describeStudent).orElse("none"));

        List<Student> allStudents = students.findAll();
        System.out.println("list              -> " + allStudents.size() + " student(s), new one included: "
                + allStudents.contains(student));
        check(allStudents.contains(student), "findAll did not return the new student");

        Student renamedStudent = new Student(student.studentId(), guardianId, "DAL Demo Student (renamed)");
        check(students.update(renamedStudent), "update reported no row changed");
        System.out.println("update            -> "
                + describeStudent(students.findById(student.studentId()).orElseThrow()));
        System.out.println("update missing id -> "
                + students.update(new Student(NON_EXISTENT_ID, guardianId, "Nobody")));

        System.out.println("\n== Foreign-key violation ==");
        demonstrateForeignKeyViolation(connection, students);
        check(students.findById(student.studentId()).isPresent(), "earlier work was lost");
        System.out.println("earlier work      -> still present, transaction still usable");

        System.out.println("\n== Delete ==");
        check(students.delete(student.studentId()), "student delete reported no row removed");
        check(students.findById(student.studentId()).isEmpty(), "student still exists after delete");
        System.out.println("student deleted   -> true, repeat delete: " + students.delete(student.studentId()));
        check(tutors.delete(tutor.tutorId()), "tutor delete reported no row removed");
        check(tutors.findById(tutor.tutorId()).isEmpty(), "tutor still exists after delete");
        System.out.println("tutor deleted     -> true, repeat delete: " + tutors.delete(tutor.tutorId()));

        System.out.println("\nRolling back; nothing was committed.");
    }

    // PostgreSQL aborts the whole transaction after an error unless it is rolled back to a savepoint.
    private static void demonstrateForeignKeyViolation(Connection connection, StudentDao students)
            throws SQLException {
        Savepoint savepoint = connection.setSavepoint("fk_violation_demo");
        try {
            students.create(Student.unsaved(NON_EXISTENT_ID, "Student Without Guardian"));
            throw new IllegalStateException("Expected a foreign-key violation, but the insert succeeded");
        } catch (DataAccessException e) {
            if (!e.isForeignKeyViolation()) {
                throw e;
            }
            System.out.println("create with a guardian that does not exist -> rejected, SQLState " + e.getSqlState());
            connection.rollback(savepoint);
            connection.releaseSavepoint(savepoint);
        }
    }

    private static String describeTutor(Tutor tutor) {
        return "#" + tutor.tutorId() + " " + tutor.fullName();
    }

    private static String describeStudent(Student student) {
        return "#" + student.studentId() + " " + student.fullName() + " (guardian #" + student.guardianId() + ")";
    }

    // Guardians are outside the DAL scope (the brief asks for Student and Tutor DAOs), so the demo
    // creates its one fixture guardian with plain SQL inside the rolled-back transaction.
    private static long insertDemoGuardian(Connection connection) throws SQLException {
        try (PreparedStatement ps = connection.prepareStatement(INSERT_GUARDIAN_SQL)) {
            ps.setString(1, DEMO_GUARDIAN_NAME);
            ps.setString(2, "0000000000");
            ps.setString(3, "dal.demo@example.invalid");
            try (ResultSet rs = ps.executeQuery()) {
                if (!rs.next()) {
                    throw new IllegalStateException("Creating the demo guardian returned no id");
                }
                return rs.getLong(1);
            }
        }
    }

    private static int countDemoGuardians(Connection connection) throws SQLException {
        try (PreparedStatement ps = connection.prepareStatement(COUNT_DEMO_GUARDIANS_SQL)) {
            ps.setString(1, DEMO_GUARDIAN_NAME);
            try (ResultSet rs = ps.executeQuery()) {
                rs.next();
                return rs.getInt(1);
            }
        }
    }

    private static void check(boolean condition, String message) {
        if (!condition) {
            throw new IllegalStateException("Demo check failed: " + message);
        }
    }
}
