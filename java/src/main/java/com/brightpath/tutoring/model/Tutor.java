package com.brightpath.tutoring.model;

import java.util.Objects;

/**
 * A tutor row. {@code tutorId} is null until the database has assigned it.
 */
public record Tutor(Long tutorId, String fullName) {

    public Tutor {
        Objects.requireNonNull(fullName, "fullName");
        if (fullName.isBlank()) {
            throw new IllegalArgumentException("fullName must not be blank");
        }
    }

    /** A tutor that has not been saved yet, so it has no id. */
    public static Tutor unsaved(String fullName) {
        return new Tutor(null, fullName);
    }
}
