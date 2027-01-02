'use strict';

const crypto = require('crypto');
const { query } = require('./db');
const { instructorsFromCourseData, INSTRUCTORS_JSON_SQL } = require('./instructorUtils');

const DAY_NAME_TO_CODE = {
    Monday: 1,
    Tuesday: 2,
    Wednesday: 3,
    Thursday: 4,
    Friday: 5,
};

let activeSemesterCode = null;
let catalogCache = { courses: [], semesterCode: null, etag: '"empty"', count: 0 };
let scheduleCache = null;
let extraOccupiedCache = [];
let enrollmentsCount = 0;
let cacheReady = false;
let cacheError = null;

function normalizeSemesterCode(code) {
    return (code || '').trim();
}

function normalizeCourseCode(code) {
    return (code || '').trim().toUpperCase();
}

function normalizeKerberos(kerberos) {
    return (kerberos || '').toLowerCase().trim();
}

/** IITD student ids: aa1234567 (2 letters + 7 digits) or abc123456 (3 letters + 6 digits). */
const STUDENT_KERBEROS_RE = /^(?:[a-z]{2}[0-9]{7}|[a-z]{3}[0-9]{6})$/;

/** Same rule for Postgres `~` filters (lowercase kerberos). */
const STUDENT_KERBEROS_SQL = '^(?:[a-z]{2}[0-9]{7}|[a-z]{3}[0-9]{6})$';

/**
 * Section-suffixed roster/enrollment code (e.g. HUL271A, MTL1002B, MSL7204A).
 * Folds into its base code only when the suffixed code is absent from
 * catalog_courses and the base code is present — preserving real distinct
 * catalog courses like CLL799D and VEV731A/VEV731C.
 */
const SECTION_COURSE_SQL = '^[A-Z]{2,4}[0-9]{3,4}[A-Z]$';
const BASE_COURSE_RE = /^[A-Z]{2,4}[0-9]{3,4}$/;

function foldedCourseCodeSql(alias) {
    return `CASE
        WHEN ${alias}.course_code ~ '${SECTION_COURSE_SQL}'
         AND NOT EXISTS (
             SELECT 1 FROM catalog_courses self_c
             WHERE self_c.semester_code = ${alias}.semester_code
               AND self_c.course_code = ${alias}.course_code
         )
         AND EXISTS (
             SELECT 1 FROM catalog_courses base_c
             WHERE base_c.semester_code = ${alias}.semester_code
               AND base_c.course_code = regexp_replace(${alias}.course_code, '[A-Z]$', '')
         )
        THEN regexp_replace(${alias}.course_code, '[A-Z]$', '')
        ELSE ${alias}.course_code
    END`;
}

function isStudentKerberos(kerberos) {
    return STUDENT_KERBEROS_RE.test(normalizeKerberos(kerberos));
}

function formatEtag(raw) {
    if (!raw) return '"empty"';
    const s = String(raw);
    return s.startsWith('"') ? s : `"${s}"`;
}

function notModified(req, etag) {
    const inm = req.headers['if-none-match'];
    if (!inm || !etag) return false;
    return inm.split(',').map((s) => s.trim()).some((tag) => tag === etag || tag === `W/${etag}`);
}

async function resolveSemesterCode(semesterCode) {
    const explicit = normalizeSemesterCode(semesterCode);
    if (explicit) return explicit;
    if (activeSemesterCode) return activeSemesterCode;
    const { rows } = await query(
        'SELECT code FROM semesters WHERE is_active = true LIMIT 1',
    );
    return rows[0]?.code || null;
}

async function refreshActiveCache() {
    try {
        const { rows: semRows } = await query(
            `SELECT code, label, classes_start, last_teaching_day, academic_calendar,
                    catalog_etag, catalog_updated_at
             FROM semesters WHERE is_active = true LIMIT 1`,
        );
        if (!semRows.length) {
            activeSemesterCode = null;
            catalogCache = { courses: [], semesterCode: null, etag: '"empty"', count: 0 };
            scheduleCache = null;
            extraOccupiedCache = [];
            enrollmentsCount = 0;
            cacheReady = true;
            cacheError = null;
            console.warn('[semester-data] no active semester in database');
            return;
        }

        const sem = semRows[0];
        activeSemesterCode = sem.code;

        const { rows: courseRows } = await query(
            `SELECT course_data FROM catalog_courses
             WHERE semester_code = $1
             ORDER BY course_code`,
            [sem.code],
        );
        const courses = courseRows.map((r) => r.course_data);
        const etagRaw = sem.catalog_etag
            || crypto.createHash('sha1').update(`${sem.code}:${courses.length}:${sem.catalog_updated_at || ''}`).digest('hex');
        catalogCache = {
            courses,
            semesterCode: sem.code,
            etag: formatEtag(etagRaw),
            count: courses.length,
        };

        const cal = sem.academic_calendar && typeof sem.academic_calendar === 'object'
            ? sem.academic_calendar
            : {};
        scheduleCache = {
            semester: {
                code: sem.code,
                label: sem.label,
                classesStart: sem.classes_start.toISOString().slice(0, 10),
                lastTeachingDay: sem.last_teaching_day.toISOString().slice(0, 10),
            },
            holidays: cal.holidays || {},
            scheduleExceptions: cal.scheduleExceptions || {},
            noClassPeriods: cal.noClassPeriods || [],
        };

        const { rows: extraRows } = await query(
            `SELECT lecture_hall, day_of_week, start_time, end_time, reason
             FROM extra_occupied_slots
             WHERE semester_code = $1
             ORDER BY lecture_hall, day_of_week, start_time`,
            [sem.code],
        );
        extraOccupiedCache = extraRows.map((r) => ({
            lectureHall: r.lecture_hall,
            day: r.day_of_week,
            startTime: r.start_time,
            endTime: r.end_time,
            reason: r.reason || '',
        }));

        const { rows: countRows } = await query(
            'SELECT COUNT(DISTINCT kerberos)::int AS n FROM student_enrollments WHERE semester_code = $1',
            [sem.code],
        );
        enrollmentsCount = countRows[0]?.n || 0;

        cacheReady = true;
        cacheError = null;
        console.log(
            `[semester-data] active semester ${sem.code}: `
            + `${courses.length} courses, ${enrollmentsCount} enrolled students`,
        );
    } catch (e) {
        cacheReady = false;
        cacheError = e.message;
        console.error('[semester-data] cache refresh failed:', e.message);
        throw e;
    }
}

function ensureCacheReady() {
    if (!cacheReady) {
        const err = new Error(cacheError || 'semester_data_not_loaded');
        err.code = 'semester_data_not_loaded';
        throw err;
    }
}

async function loadCatalog(semesterCode) {
    const code = await resolveSemesterCode(semesterCode);
    if (!code) {
        return { courses: [], semesterCode: null, etag: '"empty"', count: 0 };
    }
    if (!semesterCode && code === activeSemesterCode && cacheReady) {
        return catalogCache;
    }
    const { rows } = await query(
        `SELECT s.code, s.catalog_etag, s.catalog_updated_at, c.course_data
         FROM semesters s
         LEFT JOIN catalog_courses c ON c.semester_code = s.code
         WHERE s.code = $1
         ORDER BY c.course_code`,
        [code],
    );
    if (!rows.length) {
        return { courses: [], semesterCode: code, etag: '"empty"', count: 0 };
    }
    const courses = rows.filter((r) => r.course_data).map((r) => r.course_data);
    const etagRaw = rows[0].catalog_etag
        || crypto.createHash('sha1').update(`${code}:${courses.length}:${rows[0].catalog_updated_at || ''}`).digest('hex');
    return {
        courses,
        semesterCode: code,
        etag: formatEtag(etagRaw),
        count: courses.length,
    };
}

async function loadCatalogExplorer() {
    const activeCode = await resolveSemesterCode();
    if (!activeCode) {
        return { courses: [], semesterCode: null, etag: '"empty"', count: 0, offeredCount: 0 };
    }

    const activeCatalog = await loadCatalog(activeCode);
    const activeCodes = new Set(
        activeCatalog.courses.map((c) => normalizeCourseCode(c.courseCode)),
    );

    const offeredCourses = activeCatalog.courses.map((c) => ({
        ...c,
        courseCode: normalizeCourseCode(c.courseCode),
        offeredThisSemester: true,
    }));

    const { rows } = await query(
        `SELECT DISTINCT ON (c.course_code)
            c.course_code, c.course_data, s.code AS semester_code
         FROM catalog_courses c
         JOIN semesters s ON s.code = c.semester_code
         ORDER BY c.course_code, s.code DESC`,
    );

    const inactiveCourses = [];
    for (const row of rows) {
        const code = normalizeCourseCode(row.course_code);
        if (activeCodes.has(code)) continue;
        const d = row.course_data && typeof row.course_data === 'object' ? row.course_data : {};
        inactiveCourses.push({
            ...d,
            courseCode: code,
            semesterCode: row.semester_code,
            offeredThisSemester: false,
        });
    }

    inactiveCourses.sort((a, b) => a.courseCode.localeCompare(b.courseCode));
    const courses = [...offeredCourses, ...inactiveCourses];
    const etagRaw = crypto.createHash('sha1').update(
        `${activeCatalog.etag}:${courses.length}:${inactiveCourses.length}`,
    ).digest('hex');

    return {
        courses,
        semesterCode: activeCode,
        etag: formatEtag(etagRaw),
        count: courses.length,
        offeredCount: offeredCourses.length,
    };
}

async function getAcademicCalendar(semesterCode) {
    const code = await resolveSemesterCode(semesterCode);
    if (!code) return null;
    if (!semesterCode && code === activeSemesterCode && cacheReady && scheduleCache) {
        return scheduleCache;
    }
    const { rows } = await query(
        `SELECT code, label, classes_start, last_teaching_day, academic_calendar
         FROM semesters WHERE code = $1`,
        [code],
    );
    if (!rows.length) return null;
    const sem = rows[0];
    const cal = sem.academic_calendar && typeof sem.academic_calendar === 'object'
        ? sem.academic_calendar
        : {};
    return {
        semester: {
            code: sem.code,
            label: sem.label,
            classesStart: sem.classes_start.toISOString().slice(0, 10),
            lastTeachingDay: sem.last_teaching_day.toISOString().slice(0, 10),
        },
        holidays: cal.holidays || {},
        scheduleExceptions: cal.scheduleExceptions || {},
        noClassPeriods: cal.noClassPeriods || [],
    };
}

async function getExtraOccupied(semesterCode) {
    const code = await resolveSemesterCode(semesterCode);
    if (!code) return [];
    if (!semesterCode && code === activeSemesterCode && cacheReady) {
        return extraOccupiedCache;
    }
    const { rows } = await query(
        `SELECT lecture_hall, day_of_week, start_time, end_time, reason
         FROM extra_occupied_slots
         WHERE semester_code = $1
         ORDER BY lecture_hall, day_of_week, start_time`,
        [code],
    );
    return rows.map((r) => ({
        lectureHall: r.lecture_hall,
        day: r.day_of_week,
        startTime: r.start_time,
        endTime: r.end_time,
        reason: r.reason || '',
    }));
}

async function getEnrolledCourses(kerberos, semesterCode) {
    const kid = normalizeKerberos(kerberos);
    if (!kid) return [];
    const code = await resolveSemesterCode(semesterCode);
    if (!code) return [];
    const { rows } = await query(
        `SELECT DISTINCT ${foldedCourseCodeSql('e')} AS course_code
         FROM student_enrollments e
         WHERE e.semester_code = $1 AND e.kerberos = $2
         ORDER BY course_code`,
        [code, kid],
    );
    return rows.map((r) => r.course_code);
}

async function getCourseRoster(courseCode, semesterCode) {
    const cc = normalizeCourseCode(courseCode);
    if (!cc) return [];
    const code = await resolveSemesterCode(semesterCode);
    if (!code) return [];

    // Fold section-split roster rows (e.g. HUL271A + HUL271B -> HUL271) only
    // when the base course exists in catalog_courses and the suffixed code does not.
    if (BASE_COURSE_RE.test(cc)) {
        const { rows } = await query(
            `SELECT DISTINCT ON (lower(r.student_kerberos))
                    r.student_kerberos,
                    r.student_name,
                    CASE
                        WHEN r.course_code = $2 THEN NULL
                        ELSE right(r.course_code, 1)
                    END AS section
             FROM course_rosters r
             WHERE r.semester_code = $1
               AND lower(r.student_kerberos) ~ '${STUDENT_KERBEROS_SQL}'
               AND (
                   r.course_code = $2
                   OR (
                       r.course_code >= $2
                       AND r.course_code <= $2 || 'Z'
                       AND r.course_code ~ ('^' || $2 || '[A-Z]$')
                       AND EXISTS (
                           SELECT 1 FROM catalog_courses base_c
                           WHERE base_c.semester_code = $1 AND base_c.course_code = $2
                       )
                       AND NOT EXISTS (
                           SELECT 1 FROM catalog_courses self_c
                           WHERE self_c.semester_code = $1 AND self_c.course_code = r.course_code
                       )
                   )
               )
             ORDER BY lower(r.student_kerberos), r.course_code`,
            [code, cc],
        );
        return rows
            .map((r) => ({
                id: r.student_kerberos,
                name: r.student_name || '',
                ...(r.section ? { section: r.section } : {}),
            }))
            .filter((r) => r.id);
    }

    const { rows } = await query(
        `SELECT student_kerberos, student_name FROM course_rosters
         WHERE semester_code = $1 AND course_code = $2
           AND lower(student_kerberos) ~ '${STUDENT_KERBEROS_SQL}'
         ORDER BY student_kerberos`,
        [code, cc],
    );
    return rows
        .map((r) => ({
            id: r.student_kerberos,
            name: r.student_name || '',
        }))
        .filter((r) => r.id);
}

async function getSemesterMeta(semesterCode) {
    const code = await resolveSemesterCode(semesterCode);
    if (!code) {
        return { code: null, label: null, isActive: false, catalogEtag: null, catalogCount: 0 };
    }
    const catalog = await loadCatalog(code);
    const { rows } = await query(
        'SELECT label, is_active FROM semesters WHERE code = $1',
        [code],
    );
    const sem = rows[0];
    return {
        code,
        label: sem?.label || null,
        isActive: Boolean(sem?.is_active),
        catalogEtag: catalog.etag,
        catalogCount: catalog.count,
    };
}

async function getAppReleaseConfig(platform = 'android') {
    const { rows } = await query(
        `SELECT c.version,
                c.build,
                c.download_url,
                c.minimum_version,
                c.minimum_build,
                h.release_notes AS latest_release_notes
         FROM app_release_config c
         LEFT JOIN app_release_history h
           ON h.platform = c.platform AND h.build = c.build
         WHERE c.platform = $1`,
        [platform],
    );
    if (!rows.length) {
        return {
            version: '1.0.0',
            build: 1,
            downloadUrl: 'https://classgrid.devclub.in/app/classgrid.apk',
            minimumVersion: '1.0.0',
            minimumBuild: 1,
            latestReleaseNotes: '',
        };
    }
    const r = rows[0];
    return {
        version: r.version,
        build: r.build,
        downloadUrl: r.download_url,
        minimumVersion: r.minimum_version,
        minimumBuild: r.minimum_build,
        latestReleaseNotes: r.latest_release_notes || '',
    };
}

async function listAppReleaseHistory(platform = 'android', { limit = 20, offset = 0 } = {}) {
    const safeLimit = Math.min(Math.max(Number(limit) || 20, 1), 100);
    const safeOffset = Math.max(Number(offset) || 0, 0);
    const [{ rows }, { rows: countRows }] = await Promise.all([
        query(
            `SELECT version, build, download_url, release_notes, published_at
             FROM app_release_history
             WHERE platform = $1
             ORDER BY build DESC
             LIMIT $2 OFFSET $3`,
            [platform, safeLimit, safeOffset],
        ),
        query(
            'SELECT COUNT(*)::int AS total FROM app_release_history WHERE platform = $1',
            [platform],
        ),
    ]);
    return {
        releases: rows.map((r) => ({
            version: r.version,
            build: r.build,
            downloadUrl: r.download_url,
            releaseNotes: r.release_notes || '',
            publishedAt: r.published_at,
        })),
        total: countRows[0]?.total ?? 0,
    };
}

async function getAppReleaseHistoryEntry(platform, build) {
    const buildNum = Number(build);
    if (!Number.isFinite(buildNum)) return null;
    const { rows } = await query(
        `SELECT version, build, download_url, release_notes, published_at
         FROM app_release_history
         WHERE platform = $1 AND build = $2`,
        [platform, buildNum],
    );
    if (!rows.length) return null;
    const r = rows[0];
    return {
        version: r.version,
        build: r.build,
        downloadUrl: r.download_url,
        releaseNotes: r.release_notes || '',
        publishedAt: r.published_at,
    };
}

async function getHealthStats() {
    if (!cacheReady) {
        return {
            activeSemester: activeSemesterCode,
            catalogCount: 0,
            enrolledStudents: 0,
        };
    }
    return {
        activeSemester: activeSemesterCode,
        catalogCount: catalogCache.count,
        enrolledStudents: enrollmentsCount,
    };
}

function mapOfferingRow(row) {
    const d = row.course_data && typeof row.course_data === 'object' ? row.course_data : {};
    const slot = d.slot && typeof d.slot === 'object' ? d.slot : {};
    const instructors = instructorsFromCourseData(d);
    const primary = instructors.find((i) => i.email) || instructors[0];
    return {
        semesterCode: row.semester_code,
        label: row.label || row.semester_code,
        isActive: Boolean(row.is_active),
        courseCode: row.course_code,
        courseName: d.courseName || '',
        instructor: primary?.name || d.instructor || '',
        instructorEmail: primary?.email || d.instructorEmail || null,
        instructors,
        slotName: slot.name || null,
        lectureTimingStr: slot.lectureTimingStr || null,
        lectureTiming: slot.lectureTiming || null,
        tutorialTiming: slot.tutorialTiming || null,
        labTiming: slot.labTiming || null,
        credits: d.totalCredits ?? null,
        creditStructure: d.creditStructure || null,
        lectureHall: d.lectureHall || null,
        currentStrength: d.currentStrength || null,
    };
}

async function listSemesters() {
    const { rows } = await query(
        `SELECT s.code, s.label, s.is_active,
                COUNT(c.course_code)::int AS catalog_count
         FROM semesters s
         LEFT JOIN catalog_courses c ON c.semester_code = s.code
         GROUP BY s.code, s.label, s.is_active
         ORDER BY s.code DESC`,
    );
    return rows.map((r) => ({
        code: r.code,
        label: r.label,
        isActive: Boolean(r.is_active),
        catalogCount: r.catalog_count,
    }));
}

async function getCourseOfferings(courseCode) {
    const cc = normalizeCourseCode(courseCode);
    const { rows } = await query(
        `SELECT s.code AS semester_code, s.label, s.is_active, c.course_code, c.course_data
         FROM catalog_courses c
         JOIN semesters s ON s.code = c.semester_code
         WHERE c.course_code = $1
         ORDER BY s.code DESC, c.course_code`,
        [cc],
    );
    return rows.map(mapOfferingRow);
}

async function searchInstructors(searchQuery, limit = 30) {
    const q = (searchQuery || '').trim();
    if (q.length < 2) return [];
    const pattern = `%${q.replace(/[%_\\]/g, '\\$&')}%`;
    const { rows } = await query(
        `WITH inst AS (
            SELECT
                lower(i->>'email') AS email,
                trim(i->>'name') AS name,
                c.semester_code,
                c.course_code
            FROM catalog_courses c,
            LATERAL jsonb_array_elements(${INSTRUCTORS_JSON_SQL}) AS i
            WHERE i->>'email' IS NOT NULL
              AND i->>'email' <> ''
              AND (
                  trim(i->>'name') ILIKE $1 ESCAPE '\\'
                  OR lower(i->>'email') ILIKE $1 ESCAPE '\\'
              )
         )
         SELECT
            email,
            (array_agg(name ORDER BY
                CASE WHEN name ILIKE $1 ESCAPE '\\' THEN 0 ELSE 1 END,
                length(name) ASC
            ))[1] AS name,
            COUNT(DISTINCT (semester_code, course_code))::int AS offering_count
         FROM inst
         GROUP BY email
         ORDER BY name
         LIMIT $2`,
        [pattern, limit],
    );
    return rows
        .filter((r) => r.email)
        .map((r) => ({
            name: r.name || r.email,
            email: r.email,
            offeringCount: r.offering_count,
        }));
}

async function getInstructorOfferings(email) {
    const normalized = (email || '').trim().toLowerCase();
    if (!normalized.includes('@')) return null;
    const { rows } = await query(
        `SELECT s.code AS semester_code, s.label, s.is_active, c.course_code, c.course_data
         FROM catalog_courses c
         JOIN semesters s ON s.code = c.semester_code
         WHERE EXISTS (
            SELECT 1
            FROM jsonb_array_elements(${INSTRUCTORS_JSON_SQL}) AS i
            WHERE lower(i->>'email') = $1
         )
         ORDER BY s.code DESC, c.course_code`,
        [normalized],
    );
    if (!rows.length) return null;
    const offerings = rows.map(mapOfferingRow);
    const matchName = offerings
        .flatMap((o) => o.instructors.filter((i) => i.email === normalized))
        .map((i) => i.name)
        .find(Boolean);
    return {
        instructor: { name: matchName || normalized, email: normalized },
        offerings,
    };
}

function kerberosMeta(kerberos) {
    const m = (kerberos || '').match(/^([a-z0-9]{3})([0-9]{2})/i);
    return {
        branch: m ? m[1].toUpperCase() : null,
        entryYear: m ? `20${m[2]}` : null,
    };
}

async function searchStudents(searchQuery, limit = 30) {
    const q = (searchQuery || '').trim().toLowerCase();
    if (q.length < 2) return [];
    const pattern = `%${q.replace(/[%_\\]/g, '\\$&')}%`;
    const { rows } = await query(
        `WITH matches AS (
            SELECT
                lower(r.student_kerberos) AS kerberos,
                trim(r.student_name) AS name
            FROM course_rosters r
            WHERE lower(r.student_kerberos) ~ '${STUDENT_KERBEROS_SQL}'
              AND (
                lower(r.student_kerberos) LIKE $1 ESCAPE '\\'
                OR lower(r.student_name) LIKE $1 ESCAPE '\\'
              )
         ),
         grouped AS (
            SELECT
                kerberos,
                (array_agg(name ORDER BY
                    CASE WHEN lower(name) LIKE $1 ESCAPE '\\' THEN 0 ELSE 1 END,
                    length(name) ASC
                ))[1] AS name
            FROM matches
            GROUP BY kerberos
         ),
         top_matches AS (
            SELECT kerberos, name
            FROM grouped
            ORDER BY name
            LIMIT $2
         )
         SELECT
            t.kerberos,
            t.name,
            COALESCE(e.enrollment_count, 0)::int AS enrollment_count
         FROM top_matches t
         LEFT JOIN LATERAL (
            SELECT COUNT(DISTINCT se.semester_code)::int AS enrollment_count
            FROM student_enrollments se
            WHERE lower(se.kerberos) = t.kerberos
         ) e ON true
         ORDER BY t.name`,
        [pattern, limit],
    );
    return rows
        .filter((r) => r.kerberos)
        .map((r) => ({
            kerberos: r.kerberos,
            name: r.name || r.kerberos,
            enrollmentCount: r.enrollment_count,
        }));
}

async function getStudentOfferings(kerberos) {
    const normalized = normalizeKerberos(kerberos);
    if (!normalized || !isStudentKerberos(normalized)) return null;

    const { rows: offeringRows } = await query(
        `SELECT DISTINCT ON (s.code, c.course_code)
                s.code AS semester_code, s.label, s.is_active, c.course_code, c.course_data
         FROM student_enrollments e
         JOIN catalog_courses c
            ON c.semester_code = e.semester_code
           AND c.course_code = ${foldedCourseCodeSql('e')}
         JOIN semesters s ON s.code = e.semester_code
         WHERE lower(e.kerberos) = $1
         ORDER BY s.code DESC, c.course_code`,
        [normalized],
    );

    const { rows: knownRows } = await query(
        `SELECT 1 AS ok
         FROM course_rosters
         WHERE lower(student_kerberos) = $1
         LIMIT 1`,
        [normalized],
    );
    if (!offeringRows.length && !knownRows.length) return null;

    const { rows: nameRows } = await query(
        `SELECT (array_agg(student_name ORDER BY semester_code DESC, length(student_name) DESC))[1] AS name
         FROM course_rosters
         WHERE lower(student_kerberos) = $1 AND trim(student_name) <> ''`,
        [normalized],
    );

    const { rows: hostelRows } = await query(
        `SELECT hostel FROM students WHERE kerberos = $1`,
        [normalized],
    );

    const { rows: planRows } = await query(
        `SELECT timetable_data FROM user_plans WHERE kerberos = $1`,
        [normalized],
    );

    const offerings = offeringRows.map(mapOfferingRow);
    const meta = kerberosMeta(normalized);
    const activeCodes = new Set(offerings.filter((o) => o.isActive).map((o) => o.courseCode));
    const rawTimetable = planRows[0]?.timetable_data;
    const savedTimetable = {};
    if (rawTimetable && typeof rawTimetable === 'object' && !Array.isArray(rawTimetable)) {
        for (const [code, entry] of Object.entries(rawTimetable)) {
            if (!activeCodes.has(code) || !entry || typeof entry !== 'object') continue;
            const filterSessions = (arr) => (Array.isArray(arr)
                ? arr.filter((s) => s && typeof s === 'object' && s.day && s.start && s.end)
                : null);
            const lecture = filterSessions(entry.lecture);
            const tutorial = filterSessions(entry.tutorial);
            const lab = filterSessions(entry.lab);
            if (lecture || tutorial || lab) {
                savedTimetable[code] = { lecture, tutorial, lab };
            }
        }
    }

    return {
        student: {
            kerberos: normalized,
            name: nameRows[0]?.name || normalized,
            hostel: hostelRows[0]?.hostel ?? null,
            branch: meta.branch,
            entryYear: meta.entryYear,
        },
        offerings,
        savedTimetable: Object.keys(savedTimetable).length > 0 ? savedTimetable : null,
    };
}

async function upsertStudentHostel(kerberos, hostel) {
    const normalized = normalizeKerberos(kerberos);
    const value = (hostel || '').toString().trim();
    if (!normalized || !value) return;
    await query(
        `INSERT INTO students (kerberos, hostel, updated_at)
         VALUES ($1, $2, now())
         ON CONFLICT (kerberos) DO UPDATE SET
            hostel = EXCLUDED.hostel,
            updated_at = now()`,
        [normalized, value],
    );
}

async function getStudentHostel(kerberos) {
    const normalized = normalizeKerberos(kerberos);
    if (!normalized) return null;
    const { rows } = await query(
        `SELECT hostel FROM students WHERE kerberos = $1`,
        [normalized],
    );
    const value = (rows[0]?.hostel || '').toString().trim();
    return value || null;
}

function getActiveSemesterCode() {
    return activeSemesterCode;
}

function isCacheReady() {
    return cacheReady;
}

// Warm cache at module load when DATABASE_URL is set.
const config = require('./config');
if (config.databaseUrl) {
    refreshActiveCache().catch(() => {});
}

module.exports = {
    DAY_NAME_TO_CODE,
    refreshActiveCache,
    ensureCacheReady,
    loadCatalog,
    loadCatalogExplorer,
    getAcademicCalendar,
    getExtraOccupied,
    getEnrolledCourses,
    getCourseRoster,
    getSemesterMeta,
    getAppReleaseConfig,
    listAppReleaseHistory,
    getAppReleaseHistoryEntry,
    getHealthStats,
    listSemesters,
    getCourseOfferings,
    searchInstructors,
    getInstructorOfferings,
    searchStudents,
    getStudentOfferings,
    upsertStudentHostel,
    getStudentHostel,
    getActiveSemesterCode,
    resolveSemesterCode,
    isCacheReady,
    notModified,
    normalizeCourseCode,
    normalizeKerberos,
    isStudentKerberos,
};
