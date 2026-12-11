BEGIN;

CREATE TABLE guardian (
    guardian_id bigint GENERATED ALWAYS AS IDENTITY,
    full_name   varchar(100) NOT NULL,
    phone       varchar(20)  NOT NULL,
    email       varchar(254),
    CONSTRAINT pk_guardian PRIMARY KEY (guardian_id),
    CONSTRAINT ck_guardian_email_lowercase CHECK (email = lower(email))
);


CREATE TABLE student (
    student_id  bigint GENERATED ALWAYS AS IDENTITY,
    guardian_id bigint       NOT NULL,
    full_name   varchar(100) NOT NULL,
    CONSTRAINT pk_student PRIMARY KEY (student_id),
    CONSTRAINT fk_student_guardian FOREIGN KEY (guardian_id)
        REFERENCES guardian (guardian_id) ON DELETE RESTRICT
);


CREATE TABLE tutor (
    tutor_id  bigint GENERATED ALWAYS AS IDENTITY,
    full_name varchar(100) NOT NULL,
    CONSTRAINT pk_tutor PRIMARY KEY (tutor_id)
);


CREATE TABLE subject (
    subject_id bigint GENERATED ALWAYS AS IDENTITY,
    name       varchar(50) NOT NULL,
    CONSTRAINT pk_subject PRIMARY KEY (subject_id),
    CONSTRAINT uq_subject_name UNIQUE (name)
);


CREATE TABLE tutor_subject (
    tutor_id   bigint NOT NULL,
    subject_id bigint NOT NULL,
    CONSTRAINT pk_tutor_subject PRIMARY KEY (tutor_id, subject_id),
    CONSTRAINT fk_tutor_subject_tutor FOREIGN KEY (tutor_id)
        REFERENCES tutor (tutor_id) ON DELETE CASCADE,
    CONSTRAINT fk_tutor_subject_subject FOREIGN KEY (subject_id)
        REFERENCES subject (subject_id) ON DELETE CASCADE
);


CREATE TABLE app_user (
    user_id   bigint GENERATED ALWAYS AS IDENTITY,
    full_name varchar(100) NOT NULL,
    CONSTRAINT pk_app_user PRIMARY KEY (user_id)
);

COMMIT;