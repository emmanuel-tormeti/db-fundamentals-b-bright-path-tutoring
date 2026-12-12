package com.brightpath.tutoring.dao;

import com.brightpath.tutoring.model.Tutor;

import java.util.List;
import java.util.Optional;

/**
 * Persistence operations for {@link Tutor}.
 * Every method throws {@link DataAccessException} if the database rejects the operation.
 */
public interface TutorDao {

    /**
     * Inserts a new tutor and returns a copy carrying the generated id.
     *
     * @throws IllegalArgumentException if the tutor already has an id
     */
    Tutor create(Tutor tutor);

    /** Returns the tutor with this id, or empty if there is none. */
    Optional<Tutor> findById(long tutorId);

    /** Returns all tutors ordered by id. There is no pagination, so use it only where the full list is wanted. */
    List<Tutor> findAll();

    /**
     * Updates the name of an existing tutor.
     *
     * @return true if a row was updated, false if no tutor has this id
     * @throws IllegalArgumentException if the tutor has no id
     */
    boolean update(Tutor tutor);

    /**
     * Deletes the tutor with this id.
     *
     * @return true if a row was deleted, false if no tutor has this id
     * @throws DataAccessException for example when sessions still reference the tutor
     */
    boolean delete(long tutorId);
}
