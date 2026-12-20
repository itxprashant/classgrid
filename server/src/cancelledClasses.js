'use strict';

const express = require('express');
const config = require('./config');
const db = require('./db');
const { requireSession, readSession } = require('./session');
const { recordAuditSafe } = require('./auditLog');

const router = express.Router();

const SESSION_KINDS = new Set(['lecture', 'tutorial', 'lab']);
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const HHMM_RE = /^[0-2][0-9][0-5][0-9]$/;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

function pgDateToKey(val) {
    if (!val) return '';
    if (typeof val === 'string') return val.slice(0, 10);
    const y = val.getUTCFullYear();
    const m = String(val.getUTCMonth() + 1).padStart(2, '0');
    const d = String(val.getUTCDate()).padStart(2, '0');
    return `${y}-${m}-${d}`;
}

function normalizeCourseCode(code) {
    return String(code || '').trim().toUpperCase();
}

function normalizeHHMM(value) {
    if (value == null || value === '') return null;
    const s = String(value).trim();
    const colon = s.match(/^(\d{2}):(\d{2})$/);
    if (colon) return `${colon[1]}${colon[2]}`;
    if (HHMM_RE.test(s)) return s;
    return null;
}

function parseCourseList(raw) {
    if (!raw || typeof raw !== 'string') return [];
    return [...new Set(
        raw.split(',')
            .map((c) => normalizeCourseCode(c))
            .filter(Boolean),
    )];
}

function rowToCancellation(row) {
    return {
        id: row.id,
        courseCode: row.course_code,
        date: pgDateToKey(row.cancel_date),
        kind: row.session_kind,
        start: row.start_hhmm,
        end: row.end_hhmm,
        note: row.note || '',
        createdBy: {
            kerberos: row.created_kerberos || undefined,
            name: row.created_name,
            at: row.created_at.toISOString(),
        },
    };
}

function actorFromSession(session) {
    return {
        kerberos: session.kerberos ? String(session.kerberos).trim().toLowerCase() : null,
        name: (session.name || session.kerberos || 'Unknown').trim(),
    };
}

function dbUnavailable(res) {
    res.status(503).json({ error: 'database_unavailable' });
}

router.get('/cancelled-classes', async (req, res) => {
    if (!config.databaseUrl) {
        dbUnavailable(res);
        return;
    }

    const from = String(req.query.from || '').trim();
    const to = String(req.query.to || '').trim();
    if (!DATE_RE.test(from) || !DATE_RE.test(to) || from > to) {
        res.status(400).json({ error: 'invalid_range' });
        return;
    }

    let courses = parseCourseList(req.query.courses);
    const session = readSession(req);
    if (session && session.kerberos) {
        const coursesRouter = require('./courses');
        const enrolled = (await coursesRouter.getEnrolledCourses(session.kerberos))
            .map(normalizeCourseCode);
        courses = [...new Set([...courses, ...enrolled])];
    }

    if (courses.length === 0) {
        res.json({ cancellations: [] });
        return;
    }

    try {
        const result = await db.query(
            `SELECT id, course_code, cancel_date, session_kind, start_hhmm, end_hhmm,
                    note, created_kerberos, created_name, created_at
             FROM cancelled_classes
             WHERE cancel_date >= $1::date
               AND cancel_date <= $2::date
               AND course_code = ANY($3::text[])
             ORDER BY cancel_date ASC, course_code ASC, start_hhmm ASC`,
            [from, to, courses],
        );
        res.json({ cancellations: result.rows.map(rowToCancellation) });
    } catch (e) {
        console.error('[cancelled-classes] list failed:', e.message);
        res.status(500).json({ error: 'internal_error' });
    }
});

router.post('/cancelled-classes', requireSession, async (req, res) => {
    if (!config.databaseUrl) {
        dbUnavailable(res);
        return;
    }

    const body = req.body || {};
    const courseCode = normalizeCourseCode(body.courseCode);
    const date = String(body.date || '').trim();
    const kind = String(body.kind || '').trim().toLowerCase();
    const start = normalizeHHMM(body.start);
    const end = normalizeHHMM(body.end);
    const note = String(body.note || '').trim().slice(0, 2000);

    if (!courseCode) {
        res.status(400).json({ error: 'invalid_course' });
        return;
    }
    if (!DATE_RE.test(date)) {
        res.status(400).json({ error: 'invalid_date' });
        return;
    }
    if (!SESSION_KINDS.has(kind)) {
        res.status(400).json({ error: 'invalid_kind' });
        return;
    }
    if (!start || !end || start >= end) {
        res.status(400).json({ error: 'invalid_schedule' });
        return;
    }

    const actor = actorFromSession(req.session);

    try {
        const result = await db.query(
            `INSERT INTO cancelled_classes (
                course_code, cancel_date, session_kind, start_hhmm, end_hhmm, note,
                created_kerberos, created_name
             ) VALUES ($1, $2::date, $3, $4, $5, $6, $7, $8)
             ON CONFLICT (course_code, cancel_date, session_kind, start_hhmm, end_hhmm)
             DO UPDATE SET
                note = EXCLUDED.note,
                created_kerberos = EXCLUDED.created_kerberos,
                created_name = EXCLUDED.created_name,
                created_at = now()
             RETURNING id, course_code, cancel_date, session_kind, start_hhmm, end_hhmm,
                       note, created_kerberos, created_name, created_at`,
            [
                courseCode,
                date,
                kind,
                start,
                end,
                note,
                actor.kerberos,
                actor.name,
            ],
        );
        const row = result.rows[0];
        recordAuditSafe({
            req,
            action: 'cancelled_class.created',
            targetKind: 'cancelled_class',
            targetId: row.id,
            metadata: {
                courseCode: row.course_code,
                date: pgDateToKey(row.cancel_date),
                kind: row.session_kind,
                start: row.start_hhmm,
                end: row.end_hhmm,
            },
        });
        res.status(201).json({ cancellation: rowToCancellation(row) });
    } catch (e) {
        console.error('[cancelled-classes] create failed:', e.message);
        res.status(500).json({ error: 'internal_error' });
    }
});

// Any signed-in user may undo a cancel (same openness as shared course events).
router.delete('/cancelled-classes/:id', requireSession, async (req, res) => {
    if (!config.databaseUrl) {
        dbUnavailable(res);
        return;
    }

    const id = String(req.params.id || '').trim();
    if (!UUID_RE.test(id)) {
        res.status(400).json({ error: 'invalid_id' });
        return;
    }

    try {
        const result = await db.query(
            `DELETE FROM cancelled_classes WHERE id = $1::uuid
             RETURNING id, course_code, cancel_date, session_kind, start_hhmm, end_hhmm`,
            [id],
        );
        if (result.rowCount === 0) {
            res.status(404).json({ error: 'not_found' });
            return;
        }
        const row = result.rows[0];
        recordAuditSafe({
            req,
            action: 'cancelled_class.deleted',
            targetKind: 'cancelled_class',
            targetId: row.id,
            metadata: {
                courseCode: row.course_code,
                date: pgDateToKey(row.cancel_date),
                kind: row.session_kind,
                start: row.start_hhmm,
                end: row.end_hhmm,
            },
        });
        res.json({ ok: true, id: row.id });
    } catch (e) {
        console.error('[cancelled-classes] delete failed:', e.message);
        res.status(500).json({ error: 'internal_error' });
    }
});

module.exports = router;
