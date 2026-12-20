#!/usr/bin/env node
'use strict';

/**
 * Patch lecture/tutorial/lab timing strings on one catalog course and bump ETag.
 *
 * Usage:
 *   DATABASE_URL=... node scripts/db/update_course_slot.js \
 *     --semester=2601 --course=CVL100 \
 *     --lecture-timing=208000900,508000900 \
 *     --lecture-str='TF 08:00-09:00'
 *
 * Production (use + for spaces in --lecture-str — run_on_prod eats quotes):
 *   ./scripts/db/run_on_prod.sh update_course_slot.js \
 *     --semester=2601 --course=CVL100 \
 *     --lecture-timing=208000900,508000900 \
 *     --lecture-str=TF+08:00-09:00
 *   ./deploy.sh --api
 *
 * Timing chunks: DHHMMHHMM (D: 1=Mon … 5=Fri), comma-separated.
 */

const { withClient, parseArgs, computeCatalogEtag } = require('./pg');

const args = parseArgs(process.argv);
const semesterCode = args.semester;
const courseCode = (args.course || '').toUpperCase();
const lectureTiming = args['lecture-timing'];
const lectureStr = args['lecture-str'];
const tutorialTiming = args['tutorial-timing'];
const labTiming = args['lab-timing'];

const hasPatch = [lectureTiming, lectureStr, tutorialTiming, labTiming]
    .some((v) => v !== undefined);

if (!semesterCode || !courseCode || !hasPatch) {
    console.error(
        'Usage: node scripts/db/update_course_slot.js --semester=CODE --course=CODE '
        + '[--lecture-timing=…] [--lecture-str=…] [--tutorial-timing=…] [--lab-timing=…]',
    );
    process.exit(1);
}

function normalizeTiming(v) {
    if (v === undefined) return undefined;
    if (v === '' || v === 'null') return null;
    return String(v);
}

/** Spaces in --lecture-str often break through run_on_prod quoting; allow '+'. */
function normalizeStr(v) {
    if (v === undefined) return undefined;
    return String(v).replace(/\+/g, ' ');
}

async function main() {
    await withClient(async (client) => {
        const { rows } = await client.query(
            `SELECT course_data FROM catalog_courses
             WHERE semester_code = $1 AND course_code = $2`,
            [semesterCode, courseCode],
        );
        if (!rows.length) {
            throw new Error(`Course ${courseCode} not found in semester ${semesterCode}`);
        }

        const data = { ...rows[0].course_data };
        const slot = { ...(data.slot || {}) };
        const before = {
            lectureTiming: slot.lectureTiming || null,
            lectureTimingStr: slot.lectureTimingStr || '',
            tutorialTiming: slot.tutorialTiming || null,
            labTiming: slot.labTiming || null,
        };

        if (lectureTiming !== undefined) slot.lectureTiming = normalizeTiming(lectureTiming);
        if (lectureStr !== undefined) slot.lectureTimingStr = normalizeStr(lectureStr);
        if (tutorialTiming !== undefined) slot.tutorialTiming = normalizeTiming(tutorialTiming);
        if (labTiming !== undefined) slot.labTiming = normalizeTiming(labTiming);
        data.slot = slot;

        await client.query('BEGIN');
        await client.query(
            `UPDATE catalog_courses SET course_data = $3::jsonb
             WHERE semester_code = $1 AND course_code = $2`,
            [semesterCode, courseCode, JSON.stringify(data)],
        );
        const now = new Date().toISOString();
        const { rows: countRows } = await client.query(
            'SELECT COUNT(*)::int AS n FROM catalog_courses WHERE semester_code = $1',
            [semesterCode],
        );
        const etag = computeCatalogEtag(semesterCode, countRows[0].n, now);
        await client.query(
            `UPDATE semesters
             SET catalog_etag = $2, catalog_updated_at = now(), updated_at = now()
             WHERE code = $1`,
            [semesterCode, etag],
        );
        await client.query('COMMIT');

        console.log(`Updated ${courseCode} (${semesterCode})`);
        console.log('before:', JSON.stringify(before));
        console.log('after:', JSON.stringify({
            lectureTiming: slot.lectureTiming || null,
            lectureTimingStr: slot.lectureTimingStr || '',
            tutorialTiming: slot.tutorialTiming || null,
            labTiming: slot.labTiming || null,
        }));
        console.log('etag:', etag);
    });
}

main().catch((e) => {
    console.error(e.message || e);
    process.exit(1);
});
