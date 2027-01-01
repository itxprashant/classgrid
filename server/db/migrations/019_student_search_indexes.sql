-- Speed up student explorer search and profile lookups.
-- searchStudents() uses case-insensitive substring matching on course_rosters;
-- pg_trgm GIN indexes accelerate 3+ char LIKE '%...%' queries, and the btree
-- index on lower(student_enrollments.kerberos) avoids full scans for profile
-- loads and per-result semester counts.

CREATE EXTENSION IF NOT EXISTS pg_trgm;

CREATE INDEX IF NOT EXISTS course_rosters_student_name_trgm_idx
    ON course_rosters USING gin (lower(student_name) gin_trgm_ops);

CREATE INDEX IF NOT EXISTS course_rosters_student_kerberos_trgm_idx
    ON course_rosters USING gin (lower(student_kerberos) gin_trgm_ops);

CREATE INDEX IF NOT EXISTS student_enrollments_kerberos_lower_idx
    ON student_enrollments (lower(kerberos));
