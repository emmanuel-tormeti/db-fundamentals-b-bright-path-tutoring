package com.brightpath.tutoring.model;

import java.util.Objects;

/**
 * A student row. {@code studentId} is null until the database has assigned it.
 */
public record Student(Long studentId, long guardianId, String fullName) {

    public Student {
        Objects.requireNonNull(fullName, "fullName");
        if (fullName.isBlank()) {
            throw new IllegalArgumentException("fullName must not be blank");
        }
    }

    /** A student that has not been saved yet, so it has no id. */
    public static Student unsaved(long guardianId, String fullName) {
        return new Student(null, guardianId, fullName);
    }
}