package com.brightpath.tutoring.dao;

import com.brightpath.tutoring.model.Student;

import java.util.List;
import java.util.Optional;

/**
 * Persistence operations for {@link Student}.
 * Every method throws {@link DataAccessException} if the database rejects the operation.
 */
public interface StudentDao {

    /**
     * Inserts a new student and returns a copy carrying the generated id.
     *
     * @throws IllegalArgumentException if the student already has an id
     * @throws DataAccessException      for example when the guardian does not exist
     */
    Student create(Student student);

    /** Returns the student with this id, or empty if there is none. */
    Optional<Student> findById(long studentId);

    /** Returns all students ordered by id. There is no pagination, so use it only where the full list is wanted. */
    List<Student> findAll();

    /**
     * Updates the guardian and name of an existing student.
     *
     * @return true if a row was updated, false if no student has this id
     * @throws IllegalArgumentException if the student has no id
     */
    boolean update(Student student);

    /**
     * Deletes the student with this id.
     *
     * @return true if a row was deleted, false if no student has this id
     * @throws DataAccessException for example when sessions or rates still reference the student
     */
    boolean delete(long studentId);
}
