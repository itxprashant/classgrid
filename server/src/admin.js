'use strict';

const express = require('express');
const config = require('./config');
const db = require('./db');
const { requireAdmin } = require('./adminAuth');
const semesterData = require('./semesterData');
const { recordAuditSafe, rowToAuditEntry, enrichAuditActorNames } = require('./auditLog');
const {
    mailConfigured,
    buildFeedbackDraft,
    buildReportDraft,
    sendEmail,
    loadTemplate,
    saveTemplate,
} = require('./mail');

const router = express.Router();

const REPORT_STATUSES = new Set(['open', 'reviewed', 'dismissed', 'actioned']);
const FEEDBACK_CATEGORIES = new Set(['feature', 'improvement', 'bug', 'other']);
const EMAIL_TEMPLATE_NAMES = new Set(['feedback-review', 'report-review']);
const COURSE_CODE_RE = /^[A-Za-z0-9]{2,16}$/;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

function reportContextLabel(snapshot, fallback = '') {
    if (!snapshot || typeof snapshot !== 'object') return fallback;
    if (snapshot.kind === 'course_event') {
        return [snapshot.courseCode, snapshot.title, snapshot.date].filter(Boolean).join(' · ') || fallback;
    }
    if (snapshot.kind === 'course_policy') {
        return snapshot.courseCode ? `${snapshot.courseCode} · course policy` : fallback;
    }
    if (snapshot.kind === 'occupied_room') {
        return [snapshot.room, snapshot.date].filter(Boolean).join(' · ') || fallback;
    }
    if (snapshot.kind === 'other') {
        return snapshot.label || snapshot.pageContext || fallback;
    }
    return fallback;
}

function dbUnavailable(res) {
    res.status(503).json({ error: 'database_unavailable' });
}

function clampInt(raw, fallback, min, max) {
    const n = Number.parseInt(String(raw ?? ''), 10);
    if (!Number.isFinite(n)) return fallback;
    return Math.min(max, Math.max(min, n));
}

function rowToFeedback(row) {
    return {
        id: row.id,
        kerberos: row.kerberos || null,
        reporterName: row.reporter_name || null,
        reporterEmail: row.reporter_email || null,
        message: row.message,
        category: row.category,
        pageContext: row.page_context || null,
        client: row.client,
        status: row.status || 'open',
        reviewedByKerberos: row.reviewed_by_kerberos || null,
        reviewedAt: row.reviewed_at ? row.reviewed_at.toISOString() : null,
        createdAt: row.created_at.toISOString(),
    };
}

function rowToReport(row) {
    return {
        id: row.id,
        reporterKerberos: row.reporter_kerberos,
        reporterName: row.reporter_name,
        targetKind: row.target_kind,
        targetId: row.target_id,
        targetSnapshot: row.target_snapshot || {},
        reason: row.reason,
        details: row.details || '',
        status: row.status,
        reviewedByKerberos: row.reviewed_by_kerberos || null,
        reviewedAt: row.reviewed_at ? row.reviewed_at.toISOString() : null,
        createdAt: row.created_at.toISOString(),
    };
}

router.use(requireAdmin);

router.get('/me', (req, res) => {
    res.json({ ok: true, kerberos: req.adminKerberos });
});

router.get('/summary', async (req, res) => {
    if (!config.databaseUrl) {
        dbUnavailable(res);
        return;
    }

    try {
        const [health, explorer, feedbackCounts, openReports] = await Promise.all([
            semesterData.getHealthStats(),
            semesterData.loadCatalogExplorer(),
            db.query(
                `SELECT
                    COUNT(*)::int AS total,
                    COUNT(*) FILTER (WHERE status = 'open')::int AS open,
                    COUNT(*) FILTER (WHERE created_at >= now() - interval '24 hours')::int AS last24h,
                    COUNT(*) FILTER (WHERE created_at >= now() - interval '7 days')::int AS last7d
                 FROM app_feedback`,
            ),
            db.query(
                `SELECT COUNT(*)::int AS open_count FROM content_reports WHERE status = 'open'`,
            ),
        ]);

        res.json({
            health: {
                activeSemester: health.activeSemester,
                catalogCount: health.catalogCount,
                enrolledStudents: health.enrolledStudents,
                semesterDataLoaded: semesterData.isCacheReady(),
            },
            explorer: {
                semesterCode: explorer.semesterCode,
                count: explorer.count,
                offeredCount: explorer.offeredCount,
            },
            feedback: feedbackCounts.rows[0],
            reports: {
                open: openReports.rows[0].open_count,
            },
        });
    } catch (e) {
        console.error('[admin] summary failed:', e.message);
        res.status(500).json({ error: 'internal_error' });
    }
});

/** Logged-in users from auth.login audit rows (most recent login first). */
router.get('/users', async (req, res) => {
    if (!config.databaseUrl) {
        dbUnavailable(res);
        return;
    }

    const limit = clampInt(req.query.limit, 50, 1, 200);
    const offset = clampInt(req.query.offset, 0, 0, 100000);
    const clientRaw = String(req.query.client || '').trim().toLowerCase();
    const clientFilter = clientRaw === 'web' || clientRaw === 'android' ? clientRaw : '';
    const q = String(req.query.q || '').trim().toLowerCase();

    const conditions = [
        `action = 'auth.login'`,
        `actor_kerberos IS NOT NULL`,
        `trim(actor_kerberos) <> ''`,
    ];
    const params = [];
    let i = 1;

    if (clientFilter) {
        conditions.push(`client = $${i++}`);
        params.push(clientFilter);
    }
    if (q) {
        conditions.push(`(
            lower(actor_kerberos) ILIKE $${i} ESCAPE '\\'
            OR coalesce(actor_name, '') ILIKE $${i} ESCAPE '\\'
        )`);
        params.push(`%${q.replace(/[%_\\]/g, '\\$&')}%`);
        i += 1;
    }

    const where = `WHERE ${conditions.join(' AND ')}`;

    try {
        const [list, count] = await Promise.all([
            db.query(
                `WITH logins AS (
                    SELECT
                        lower(actor_kerberos) AS kerberos,
                        (array_agg(trim(actor_name) ORDER BY occurred_at DESC)
                            FILTER (
                                WHERE actor_name IS NOT NULL
                                  AND trim(actor_name) <> ''
                                  AND lower(trim(actor_name)) <> lower(actor_kerberos)
                            )
                        )[1] AS name,
                        (array_agg(client ORDER BY occurred_at DESC))[1] AS client,
                        MAX(occurred_at) AS last_login_at,
                        MIN(occurred_at) AS first_login_at,
                        COUNT(*)::int AS login_count
                    FROM app_audit_log
                    ${where}
                    GROUP BY lower(actor_kerberos)
                 )
                 SELECT kerberos, name, client, last_login_at, first_login_at, login_count
                 FROM logins
                 ORDER BY last_login_at DESC
                 LIMIT $${i++} OFFSET $${i}`,
                [...params, limit, offset],
            ),
            db.query(
                `SELECT COUNT(*)::int AS total FROM (
                    SELECT lower(actor_kerberos)
                    FROM app_audit_log
                    ${where}
                    GROUP BY lower(actor_kerberos)
                 ) t`,
                params,
            ),
        ]);

        const users = list.rows.map((row) => ({
            kerberos: row.kerberos,
            name: row.name || null,
            client: row.client || null,
            lastLoginAt: row.last_login_at ? row.last_login_at.toISOString() : null,
            firstLoginAt: row.first_login_at ? row.first_login_at.toISOString() : null,
            loginCount: row.login_count || 0,
        }));

        // Fill missing names from course_rosters (same helper as audit log).
        const actors = users.map((u) => ({
            actorKerberos: u.kerberos,
            actorName: u.name,
        }));
        await enrichAuditActorNames(actors);
        actors.forEach((a, idx) => {
            if (a.actorName) users[idx].name = a.actorName;
        });

        res.json({
            users,
            total: count.rows[0].total,
            limit,
            offset,
            client: clientFilter || null,
            q: q || null,
        });
    } catch (e) {
        console.error('[admin] users list failed:', e.message);
        res.status(500).json({ error: 'internal_error' });
    }
});

router.get('/feedback', async (req, res) => {
    if (!config.databaseUrl) {
        dbUnavailable(res);
        return;
    }

    const limit = clampInt(req.query.limit, 50, 1, 100);
    const offset = clampInt(req.query.offset, 0, 0, 100000);
    const status = String(req.query.status || 'open').trim().toLowerCase();
    const statusFilter = REPORT_STATUSES.has(status) ? status : 'open';
    const category = String(req.query.category || '').trim().toLowerCase();

    const conditions = ['status = $1'];
    const filterParams = [statusFilter];
    if (category && FEEDBACK_CATEGORIES.has(category)) {
        filterParams.push(category);
        conditions.push(`category = $${filterParams.length}`);
    }
    const where = ` WHERE ${conditions.join(' AND ')}`;
    const listParams = [...filterParams, limit, offset];
    const limitParam = filterParams.length + 1;
    const offsetParam = filterParams.length + 2;

    try {
        const [list, count] = await Promise.all([
            db.query(
                `SELECT id, kerberos, reporter_name, reporter_email, message, category,
                        page_context, client, status, reviewed_by_kerberos, reviewed_at, created_at
                 FROM app_feedback
                 ${where}
                 ORDER BY created_at DESC
                 LIMIT $${limitParam} OFFSET $${offsetParam}`,
                listParams,
            ),
            db.query(
                `SELECT COUNT(*)::int AS total FROM app_feedback${where}`,
                filterParams,
            ),
        ]);

        res.json({
            items: list.rows.map(rowToFeedback),
            total: count.rows[0].total,
            limit,
            offset,
            status: statusFilter,
        });
    } catch (e) {
        console.error('[admin] feedback list failed:', e.message);
        res.status(500).json({ error: 'internal_error' });
    }
});

router.patch('/feedback/:id', async (req, res) => {
    if (!config.databaseUrl) {
        dbUnavailable(res);
        return;
    }

    const id = String(req.params.id || '').trim();
    if (!UUID_RE.test(id)) {
        res.status(400).json({ error: 'invalid_id' });
        return;
    }

    const status = String(req.body?.status || '').trim().toLowerCase();
    if (!REPORT_STATUSES.has(status)) {
        res.status(400).json({ error: 'invalid_status' });
        return;
    }

    try {
        const prior = await db.query(
            'SELECT status FROM app_feedback WHERE id = $1::uuid',
            [id],
        );
        if (prior.rowCount === 0) {
            res.status(404).json({ error: 'not_found' });
            return;
        }
        const fromStatus = prior.rows[0].status;

        const result = await db.query(
            `UPDATE app_feedback
             SET status = $2,
                 reviewed_by_kerberos = $3,
                 reviewed_at = now()
             WHERE id = $1::uuid
             RETURNING id, kerberos, reporter_name, reporter_email, message, category,
                       page_context, client, status, reviewed_by_kerberos, reviewed_at, created_at`,
            [id, status, req.adminKerberos],
        );
        const row = result.rows[0];
        recordAuditSafe({
            req,
            action: 'admin.feedback.reviewed',
            targetKind: 'app_feedback',
            targetId: row.id,
            metadata: {
                fromStatus,
                toStatus: status,
                category: row.category,
            },
        });
        res.json({ feedback: rowToFeedback(row) });
    } catch (e) {
        console.error('[admin] feedback patch failed:', e.message);
        res.status(500).json({ error: 'internal_error' });
    }
});

router.get('/feedback/:id/email-draft', async (req, res) => {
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
            `SELECT id, kerberos, reporter_name, reporter_email, message, category,
                    page_context, client, status, reviewed_by_kerberos, reviewed_at, created_at
             FROM app_feedback WHERE id = $1::uuid`,
            [id],
        );
        if (result.rowCount === 0) {
            res.status(404).json({ error: 'not_found' });
            return;
        }
        const draft = buildFeedbackDraft(result.rows[0]);
        if (!draft.to) {
            res.status(400).json({ error: 'no_recipient' });
            return;
        }
        res.json({
            draft,
            mailConfigured: mailConfigured(),
        });
    } catch (e) {
        console.error('[admin] feedback email-draft failed:', e.message);
        res.status(500).json({ error: 'internal_error' });
    }
});

router.post('/feedback/:id/email', async (req, res) => {
    if (!config.databaseUrl) {
        dbUnavailable(res);
        return;
    }
    if (!mailConfigured()) {
        res.status(503).json({ error: 'mail_unconfigured' });
        return;
    }
    const id = String(req.params.id || '').trim();
    if (!UUID_RE.test(id)) {
        res.status(400).json({ error: 'invalid_id' });
        return;
    }
    try {
        const result = await db.query(
            `SELECT id, kerberos, reporter_name, reporter_email, message, category
             FROM app_feedback WHERE id = $1::uuid`,
            [id],
        );
        if (result.rowCount === 0) {
            res.status(404).json({ error: 'not_found' });
            return;
        }
        const row = result.rows[0];
        const draft = buildFeedbackDraft(row);
        const to = String(req.body?.to || draft.to || '').trim().toLowerCase();
        const subject = String(req.body?.subject ?? draft.subject).trim();
        const body = String(req.body?.body ?? draft.body);
        if (!to) {
            res.status(400).json({ error: 'no_recipient' });
            return;
        }
        const sent = await sendEmail({ to, subject, body });
        recordAuditSafe({
            req,
            action: 'admin.feedback.emailed',
            targetKind: 'app_feedback',
            targetId: row.id,
            metadata: {
                to: sent.to,
                subject: sent.subject,
                category: row.category,
            },
        });
        res.json({ ok: true, email: sent });
    } catch (e) {
        console.error('[admin] feedback email failed:', e.message);
        res.status(e.code === 'mail_unconfigured' ? 503 : 400).json({
            error: e.code || 'mail_send_failed',
        });
    }
});

router.get('/reports', async (req, res) => {
    if (!config.databaseUrl) {
        dbUnavailable(res);
        return;
    }

    const limit = clampInt(req.query.limit, 50, 1, 100);
    const offset = clampInt(req.query.offset, 0, 0, 100000);
    const status = String(req.query.status || 'open').trim().toLowerCase();
    const statusFilter = REPORT_STATUSES.has(status) ? status : 'open';

    try {
        const [list, count] = await Promise.all([
            db.query(
                `SELECT id, reporter_kerberos, reporter_name, target_kind, target_id,
                        target_snapshot, reason, details, status,
                        reviewed_by_kerberos, reviewed_at, created_at
                 FROM content_reports
                 WHERE status = $3
                 ORDER BY created_at DESC
                 LIMIT $1 OFFSET $2`,
                [limit, offset, statusFilter],
            ),
            db.query(
                `SELECT COUNT(*)::int AS total FROM content_reports WHERE status = $1`,
                [statusFilter],
            ),
        ]);

        res.json({
            items: list.rows.map(rowToReport),
            total: count.rows[0].total,
            limit,
            offset,
            status: statusFilter,
        });
    } catch (e) {
        console.error('[admin] reports list failed:', e.message);
        res.status(500).json({ error: 'internal_error' });
    }
});

router.get('/audit-log', async (req, res) => {
    if (!config.databaseUrl) {
        dbUnavailable(res);
        return;
    }

    const limit = clampInt(req.query.limit, 50, 1, 100);
    const offset = clampInt(req.query.offset, 0, 0, 100000);
    const action = String(req.query.action || '').trim();
    const targetKind = String(req.query.targetKind || '').trim();
    const since = String(req.query.since || '').trim();
    const actorRaw = req.query.actorKerberos;
    const actorKerberos = actorRaw != null && actorRaw !== ''
        ? String(actorRaw).trim().toLowerCase()
        : '';

    const conditions = [];
    const params = [];
    let i = 1;

    if (action) {
        conditions.push(`action = $${i++}`);
        params.push(action);
    }
    if (targetKind) {
        conditions.push(`target_kind = $${i++}`);
        params.push(targetKind);
    }
    if (since) {
        if (!DATE_RE.test(since)) {
            res.status(400).json({ error: 'invalid_since' });
            return;
        }
        conditions.push(`occurred_at >= $${i++}::date`);
        params.push(since);
    }
    if (actorRaw != null && actorRaw !== '') {
        if (!actorKerberos) {
            res.status(400).json({ error: 'invalid_actor' });
            return;
        }
        conditions.push(`actor_kerberos = $${i++}`);
        params.push(actorKerberos);
    }

    const where = conditions.length ? ` WHERE ${conditions.join(' AND ')}` : '';
    const listParams = [...params, limit, offset];
    const limitParam = i++;
    const offsetParam = i;

    try {
        const [list, count] = await Promise.all([
            db.query(
                `SELECT id, occurred_at, action, actor_kerberos, actor_name,
                        target_kind, target_id, metadata, client, ip
                 FROM app_audit_log
                 ${where}
                 ORDER BY occurred_at DESC
                 LIMIT $${limitParam} OFFSET $${offsetParam}`,
                listParams,
            ),
            db.query(
                `SELECT COUNT(*)::int AS total FROM app_audit_log${where}`,
                params,
            ),
        ]);

        const entries = await enrichAuditActorNames(list.rows.map(rowToAuditEntry));
        res.json({
            entries,
            total: count.rows[0].total,
            limit,
            offset,
        });
    } catch (e) {
        console.error('[admin] audit-log list failed:', e.message);
        res.status(500).json({ error: 'internal_error' });
    }
});

router.patch('/reports/:id', async (req, res) => {
    if (!config.databaseUrl) {
        dbUnavailable(res);
        return;
    }

    const id = String(req.params.id || '').trim();
    if (!UUID_RE.test(id)) {
        res.status(400).json({ error: 'invalid_id' });
        return;
    }

    const status = String(req.body?.status || '').trim().toLowerCase();
    if (!REPORT_STATUSES.has(status)) {
        res.status(400).json({ error: 'invalid_status' });
        return;
    }

    try {
        const prior = await db.query(
            'SELECT status FROM content_reports WHERE id = $1::uuid',
            [id],
        );
        if (prior.rowCount === 0) {
            res.status(404).json({ error: 'not_found' });
            return;
        }
        const fromStatus = prior.rows[0].status;

        const result = await db.query(
            `UPDATE content_reports
             SET status = $2,
                 reviewed_by_kerberos = $3,
                 reviewed_at = now()
             WHERE id = $1::uuid
             RETURNING id, reporter_kerberos, reporter_name, target_kind, target_id,
                       target_snapshot, reason, details, status,
                       reviewed_by_kerberos, reviewed_at, created_at`,
            [id, status, req.adminKerberos],
        );
        const row = result.rows[0];
        recordAuditSafe({
            req,
            action: 'admin.report.reviewed',
            targetKind: 'content_report',
            targetId: row.id,
            metadata: {
                fromStatus,
                toStatus: status,
                targetKind: row.target_kind,
                targetId: row.target_id,
            },
        });
        res.json({ report: rowToReport(row) });
    } catch (e) {
        console.error('[admin] report patch failed:', e.message);
        res.status(500).json({ error: 'internal_error' });
    }
});

router.get('/reports/:id/email-draft', async (req, res) => {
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
            `SELECT id, reporter_kerberos, reporter_name, target_kind, target_id,
                    target_snapshot, reason, details, status,
                    reviewed_by_kerberos, reviewed_at, created_at
             FROM content_reports WHERE id = $1::uuid`,
            [id],
        );
        if (result.rowCount === 0) {
            res.status(404).json({ error: 'not_found' });
            return;
        }
        const row = result.rows[0];
        const draft = buildReportDraft(
            row,
            reportContextLabel(row.target_snapshot, row.target_kind),
        );
        if (!draft.to) {
            res.status(400).json({ error: 'no_recipient' });
            return;
        }
        res.json({
            draft,
            mailConfigured: mailConfigured(),
        });
    } catch (e) {
        console.error('[admin] report email-draft failed:', e.message);
        res.status(500).json({ error: 'internal_error' });
    }
});

router.post('/reports/:id/email', async (req, res) => {
    if (!config.databaseUrl) {
        dbUnavailable(res);
        return;
    }
    if (!mailConfigured()) {
        res.status(503).json({ error: 'mail_unconfigured' });
        return;
    }
    const id = String(req.params.id || '').trim();
    if (!UUID_RE.test(id)) {
        res.status(400).json({ error: 'invalid_id' });
        return;
    }
    try {
        const result = await db.query(
            `SELECT id, reporter_kerberos, reporter_name, target_kind, target_id,
                    target_snapshot, reason, details
             FROM content_reports WHERE id = $1::uuid`,
            [id],
        );
        if (result.rowCount === 0) {
            res.status(404).json({ error: 'not_found' });
            return;
        }
        const row = result.rows[0];
        const draft = buildReportDraft(
            row,
            reportContextLabel(row.target_snapshot, row.target_kind),
        );
        const to = String(req.body?.to || draft.to || '').trim().toLowerCase();
        const subject = String(req.body?.subject ?? draft.subject).trim();
        const body = String(req.body?.body ?? draft.body);
        if (!to) {
            res.status(400).json({ error: 'no_recipient' });
            return;
        }
        const sent = await sendEmail({ to, subject, body });
        recordAuditSafe({
            req,
            action: 'admin.report.emailed',
            targetKind: 'content_report',
            targetId: row.id,
            metadata: {
                to: sent.to,
                subject: sent.subject,
                targetKind: row.target_kind,
                targetId: row.target_id,
            },
        });
        res.json({ ok: true, email: sent });
    } catch (e) {
        console.error('[admin] report email failed:', e.message);
        res.status(e.code === 'mail_unconfigured' ? 503 : 400).json({
            error: e.code || 'mail_send_failed',
        });
    }
});

router.get('/email-templates/:name', (req, res) => {
    const name = String(req.params.name || '').trim();
    if (!EMAIL_TEMPLATE_NAMES.has(name)) {
        res.status(404).json({ error: 'not_found' });
        return;
    }
    try {
        res.json({
            name,
            body: loadTemplate(name),
            placeholders: name === 'feedback-review'
                ? ['name', 'kerberos', 'reply', 'quoted_message']
                : ['name', 'kerberos', 'reason', 'target', 'reply', 'quoted_message'],
        });
    } catch (e) {
        console.error('[admin] email-template get failed:', e.message);
        res.status(500).json({ error: 'internal_error' });
    }
});

router.put('/email-templates/:name', (req, res) => {
    const name = String(req.params.name || '').trim();
    if (!EMAIL_TEMPLATE_NAMES.has(name)) {
        res.status(404).json({ error: 'not_found' });
        return;
    }
    try {
        const body = saveTemplate(name, req.body?.body);
        recordAuditSafe({
            req,
            action: 'admin.email_template.updated',
            targetKind: 'email_template',
            targetId: name,
            metadata: { name, length: body.length },
        });
        res.json({ ok: true, name, body });
    } catch (e) {
        console.error('[admin] email-template put failed:', e.message);
        res.status(e.code === 'invalid_template' ? 400 : 500).json({
            error: e.code || 'internal_error',
        });
    }
});

router.delete('/content/course-events/:id', async (req, res) => {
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
            `DELETE FROM course_events WHERE id = $1::uuid
             RETURNING id, course_code, event_date, title, type`,
            [id],
        );
        if (result.rowCount === 0) {
            res.status(404).json({ error: 'not_found' });
            return;
        }
        const row = result.rows[0];
        recordAuditSafe({
            req,
            action: 'admin.course_event.deleted',
            targetKind: 'course_event',
            targetId: row.id,
            metadata: {
                id: row.id,
                courseCode: row.course_code,
                title: row.title,
                type: row.type,
            },
        });
        res.json({ ok: true, id: row.id });
    } catch (e) {
        console.error('[admin] delete course event failed:', e.message);
        res.status(500).json({ error: 'internal_error' });
    }
});

router.delete('/content/occupied-rooms/:id', async (req, res) => {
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
            `DELETE FROM occupied_rooms WHERE id = $1::uuid
             RETURNING id, room_name, occupancy_date, start_hhmm, end_hhmm`,
            [id],
        );
        if (result.rowCount === 0) {
            res.status(404).json({ error: 'not_found' });
            return;
        }
        const row = result.rows[0];
        recordAuditSafe({
            req,
            action: 'admin.occupied_room.deleted',
            targetKind: 'occupied_room',
            targetId: row.id,
            metadata: {
                id: row.id,
                room: row.room_name,
                start: row.start_hhmm,
                end: row.end_hhmm,
            },
        });
        res.json({ ok: true, id: row.id });
    } catch (e) {
        console.error('[admin] delete occupied room failed:', e.message);
        res.status(500).json({ error: 'internal_error' });
    }
});

router.delete('/content/course-policies/:semester/:courseCode', async (req, res) => {
    if (!config.databaseUrl) {
        dbUnavailable(res);
        return;
    }

    const semesterCode = String(req.params.semester || '').trim();
    const courseCode = semesterData.normalizeCourseCode(req.params.courseCode);
    if (!semesterCode || !COURSE_CODE_RE.test(courseCode)) {
        res.status(400).json({ error: 'invalid_target' });
        return;
    }

    try {
        const result = await db.query(
            `DELETE FROM course_policies
             WHERE semester_code = $1 AND course_code = $2
             RETURNING semester_code, course_code`,
            [semesterCode, courseCode],
        );
        if (result.rowCount === 0) {
            res.status(404).json({ error: 'not_found' });
            return;
        }
        const row = result.rows[0];
        recordAuditSafe({
            req,
            action: 'admin.course_policy.deleted',
            targetKind: 'course_policy',
            targetId: `${row.semester_code}:${row.course_code}`,
            metadata: {
                semesterCode: row.semester_code,
                courseCode: row.course_code,
            },
        });
        res.json({
            ok: true,
            semesterCode: row.semester_code,
            courseCode: row.course_code,
        });
    } catch (e) {
        console.error('[admin] delete course policy failed:', e.message);
        res.status(500).json({ error: 'internal_error' });
    }
});

const PUSH_AUDIENCES = new Set(['all', 'signed_in']);
const PUSH_TITLE_MAX = 120;
const PUSH_BODY_MAX = 500;

router.post('/push', async (req, res) => {
    const { isFcmConfigured, sendBroadcast } = require('./firebaseAdmin');

    if (!isFcmConfigured()) {
        res.status(503).json({ error: 'fcm_unconfigured' });
        return;
    }

    const title = String((req.body && req.body.title) || '').trim();
    const body = String((req.body && req.body.body) || '').trim();
    const audience = String((req.body && req.body.audience) || '').trim().toLowerCase();

    if (!title || title.length > PUSH_TITLE_MAX) {
        res.status(400).json({ error: 'invalid_title' });
        return;
    }
    if (!body || body.length > PUSH_BODY_MAX) {
        res.status(400).json({ error: 'invalid_body' });
        return;
    }
    if (!PUSH_AUDIENCES.has(audience)) {
        res.status(400).json({ error: 'invalid_audience' });
        return;
    }

    if (audience === 'signed_in' && !config.databaseUrl) {
        dbUnavailable(res);
        return;
    }

    try {
        const { successCount, failureCount } = await sendBroadcast({
            title,
            body,
            audience,
        });
        recordAuditSafe({
            req,
            action: 'admin.push_sent',
            targetKind: 'fcm_broadcast',
            targetId: audience,
            metadata: {
                audience,
                title,
                bodyLength: body.length,
                successCount,
                failureCount,
            },
        });
        res.json({
            ok: true,
            audience,
            successCount,
            failureCount,
        });
    } catch (e) {
        if (e.message === 'fcm_unconfigured') {
            res.status(503).json({ error: 'fcm_unconfigured' });
            return;
        }
        if (e.message === 'database_unavailable') {
            dbUnavailable(res);
            return;
        }
        console.error('[admin] push failed:', e.message);
        res.status(500).json({ error: 'internal_error' });
    }
});

module.exports = router;
