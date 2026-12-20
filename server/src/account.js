'use strict';

const crypto = require('crypto');
const express = require('express');
const config = require('./config');
const db = require('./db');
const { requireSession, clearSessionCookie } = require('./session');
const semesterData = require('./semesterData');
const { recordAudit } = require('./auditLog');

const router = express.Router();

// Deleting an account is irreversible, so the client must echo this token.
const DELETE_CONFIRMATION = 'DELETE';

/**
 * Per-user rows that exist only to serve that user. Removed outright.
 * Order does not matter (no foreign keys between them).
 */
const PRIVATE_TABLES = [
    'user_plans',
    'personal_events',
    'user_reminders',
    'user_course_attendance',
    'user_fcm_tokens',
    'students',
];

/**
 * Pseudonym written into `content_reports.reporter_kerberos`, which is
 * NOT NULL and backs a unique index. A per-user hash keeps the moderation
 * record intact without retaining the kerberos id, and cannot collide with
 * another deleted user's open report on the same target.
 */
function pseudonymFor(kerberos) {
    const digest = crypto
        .createHash('sha256')
        .update(`classgrid-deleted-user:${kerberos}`)
        .digest('hex')
        .slice(0, 24);
    return `deleted-${digest}`;
}

async function runInTransaction(fn) {
    const pool = db.getPool();
    if (!pool) throw new Error('database_not_configured');
    const client = await pool.connect();
    try {
        await client.query('BEGIN');
        const result = await fn(client);
        await client.query('COMMIT');
        return result;
    } catch (e) {
        try {
            await client.query('ROLLBACK');
        } catch (rollbackError) {
            console.error('[account] rollback failed:', rollbackError.message);
        }
        throw e;
    } finally {
        client.release();
    }
}

/**
 * Remove everything tied to one kerberos id.
 *
 * Shared content the user authored (course events, room markings, class
 * cancellations, course policies) is kept because other students rely on it;
 * only the attribution is cleared. Institute-imported data
 * (student_enrollments, course_rosters) is never touched — it mirrors IITD
 * records, not user-generated content.
 */
async function deleteAccountData(kerberos) {
    const pseudonym = pseudonymFor(kerberos);
    const counts = {};

    await runInTransaction(async (client) => {
        for (const table of PRIVATE_TABLES) {
            const { rowCount } = await client.query(
                `DELETE FROM ${table} WHERE kerberos = $1`,
                [kerberos],
            );
            counts[table] = rowCount;
        }

        // Shared UGC: keep the content, drop the author.
        const shared = [
            ['course_events', ['created_kerberos', 'updated_kerberos']],
            ['occupied_rooms', ['marked_kerberos']],
            ['cancelled_classes', ['created_kerberos']],
            ['course_policies', ['created_kerberos', 'updated_kerberos']],
        ];
        for (const [table, columns] of shared) {
            let total = 0;
            for (const column of columns) {
                const { rowCount } = await client.query(
                    `UPDATE ${table} SET ${column} = NULL WHERE ${column} = $1`,
                    [kerberos],
                );
                total += rowCount;
            }
            counts[`${table}.anonymized`] = total;
        }

        // Feedback keeps its message for the roadmap, minus the identity.
        const feedback = await client.query(
            `UPDATE app_feedback
                SET kerberos = NULL, reporter_name = NULL, reporter_email = NULL
              WHERE kerberos = $1`,
            [kerberos],
        );
        counts['app_feedback.anonymized'] = feedback.rowCount;

        const reports = await client.query(
            `UPDATE content_reports
                SET reporter_kerberos = $2, reporter_name = 'Deleted user'
              WHERE reporter_kerberos = $1`,
            [kerberos, pseudonym],
        );
        counts['content_reports.anonymized'] = reports.rowCount;

        // Audit rows keep the action trail but lose the acting identity.
        const audit = await client.query(
            `UPDATE app_audit_log
                SET actor_kerberos = NULL, actor_name = NULL
              WHERE actor_kerberos = $1`,
            [kerberos],
        );
        counts['app_audit_log.anonymized'] = audit.rowCount;
    });

    return counts;
}

router.delete('/me', requireSession, async (req, res, next) => {
    if (!config.databaseUrl) {
        res.status(503).json({ error: 'database_unavailable' });
        return;
    }

    const kerberos = semesterData.normalizeKerberos(req.session.kerberos);
    if (!kerberos) {
        res.status(400).json({ error: 'missing_kerberos' });
        return;
    }

    const confirm = req.body && typeof req.body === 'object' ? req.body.confirm : null;
    if (String(confirm || '').trim().toUpperCase() !== DELETE_CONFIRMATION) {
        res.status(400).json({ error: 'confirmation_required' });
        return;
    }

    const pseudonym = pseudonymFor(kerberos);

    try {
        const deleted = await deleteAccountData(kerberos);

        // Record the deletion under the pseudonym only — the point of the
        // request is to stop holding the kerberos id, and app_audit_log
        // keeps target_id as plain text indefinitely.
        try {
            await recordAudit({
                req,
                action: 'account.deleted',
                targetKind: 'user',
                targetId: pseudonym,
                metadata: { selfInitiated: true },
                actor: { kerberos: pseudonym, name: null },
            });
        } catch (auditError) {
            // Deletion already committed; never fail the user's request over
            // bookkeeping.
            console.error('[account] audit insert failed:', auditError.message);
        }

        clearSessionCookie(res);
        res.json({ ok: true, deleted });
    } catch (e) {
        next(e);
    }
});

module.exports = router;
module.exports.deleteAccountData = deleteAccountData;
module.exports.pseudonymFor = pseudonymFor;
