-- Shared class cancellations (one occurrence of a planner session on a date).

CREATE TABLE IF NOT EXISTS cancelled_classes (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    course_code         VARCHAR(32) NOT NULL,
    cancel_date         DATE NOT NULL,
    session_kind        VARCHAR(16) NOT NULL,
    start_hhmm          CHAR(4) NOT NULL,
    end_hhmm            CHAR(4) NOT NULL,
    note                TEXT NOT NULL DEFAULT '',
    created_kerberos    VARCHAR(64),
    created_name        VARCHAR(255) NOT NULL,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT cancelled_classes_kind_check CHECK (
        session_kind IN ('lecture', 'tutorial', 'lab')
    ),
    CONSTRAINT cancelled_classes_hhmm_check CHECK (
        start_hhmm ~ '^[0-2][0-9][0-5][0-9]$'
        AND end_hhmm ~ '^[0-2][0-9][0-5][0-9]$'
        AND start_hhmm < end_hhmm
    ),
    CONSTRAINT cancelled_classes_note_len CHECK (
        char_length(note) <= 2000
    ),
    CONSTRAINT cancelled_classes_unique UNIQUE (
        course_code, cancel_date, session_kind, start_hhmm, end_hhmm
    )
);

CREATE INDEX IF NOT EXISTS cancelled_classes_date_course_idx
    ON cancelled_classes (cancel_date, course_code);
