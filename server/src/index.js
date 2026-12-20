'use strict';

const crypto = require('crypto');
const express = require('express');
const cookieParser = require('cookie-parser');

const config = require('./config');
const authRouter = require('./auth');
const apiRouter = require('./courses');
const catalogRouter = require('./catalog');
const calendarRouter = require('./calendarEvents');
const plannerRouter = require('./planner');
const occupiedRoomsRouter = require('./occupiedRooms');
const personalEventsRouter = require('./personalEvents');
const appVersionRouter = require('./appVersion');
const semesterRoutesRouter = require('./semesterRoutes');
const remindersRouter = require('./reminders');
const attendanceRouter = require('./attendance');
const historyRouter = require('./history');
const coursePoliciesRouter = require('./coursePolicies');
const feedbackRouter = require('./feedback');
const reportsRouter = require('./reports');
const cancelledClassesRouter = require('./cancelledClasses');
const fcmTokensRouter = require('./fcmTokens');
const accountRouter = require('./account');
const adminRouter = require('./admin');

const app = express();

app.set('trust proxy', 1);
app.use((req, res, next) => {
    req.requestId = crypto.randomUUID();
    next();
});
app.use(express.json());
app.use(cookieParser());

app.use('/auth', authRouter);
app.use('/api', apiRouter);
app.use('/api', catalogRouter);
app.use('/api', calendarRouter);
app.use('/api', plannerRouter);
app.use('/api', occupiedRoomsRouter);
app.use('/api', personalEventsRouter);
app.use('/api', appVersionRouter);
app.use('/api', semesterRoutesRouter);
app.use('/api', remindersRouter);
app.use('/api', attendanceRouter);
app.use('/api', historyRouter);
app.use('/api', coursePoliciesRouter);
app.use('/api', feedbackRouter);
app.use('/api', reportsRouter);
app.use('/api', cancelledClassesRouter);
app.use('/api', fcmTokensRouter);
app.use('/api', accountRouter);
app.use('/api/admin', adminRouter);

app.get('/', (req, res) => {
    res.json({ name: 'classgrid-api', ok: true });
});

app.use((err, req, res, next) => {
    console.error('[server] unhandled error:', err && (err.stack || err.message || err));
    if (res.headersSent) return next(err);
    res.status(500).json({ error: 'internal_error' });
});

app.listen(config.port, () => {
    console.log(`[classgrid-api] listening on http://127.0.0.1:${config.port} (${config.nodeEnv})`);
    console.log(`[classgrid-api] OIDC redirect_uri: ${config.oidc.redirectUri}`);
    console.log(`[classgrid-api] frontend origin: ${config.frontendOrigin}`);
    if (config.databaseUrl) {
        console.log('[classgrid-api] database: configured');
    } else {
        console.warn('[classgrid-api] database: DATABASE_URL not set (calendar API disabled)');
    }
    if (config.firebaseServiceAccountPath) {
        console.log('[classgrid-api] FCM: service account path configured');
    } else {
        console.warn('[classgrid-api] FCM: FIREBASE_SERVICE_ACCOUNT_PATH not set (admin push disabled)');
    }
    if (config.smtpUser && config.smtpPass) {
        console.log(`[classgrid-api] SMTP: configured (from ${config.smtpFrom})`);
    } else {
        console.warn('[classgrid-api] SMTP: SMTP_USER/SMTP_PASS not set (admin email disabled)');
    }
});
