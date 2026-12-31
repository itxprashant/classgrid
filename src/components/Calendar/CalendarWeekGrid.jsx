import React, { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState, memo } from 'react';
import { getAcademicDay, formatDateKey } from '../../utils/semesterSchedule';
import { formatEventSchedule } from '../../utils/calendarEvents';
import '../Timetable/Timetable.css';
import './CalendarWeekGrid.css';

const START_HOUR = 0;
const END_HOUR = 24;
const FOCUS_HOUR = 7;
const LATE_QUIET_HOUR = 22;
const ROW_HEIGHT = 56;
const HOURS = Array.from({ length: END_HOUR - START_HOUR }, (_, i) => START_HOUR + i);
const COLS = 7;

function useNow() {
    const [now, setNow] = useState(() => new Date());
    useEffect(() => {
        const tick = () => setNow(new Date());
        const msToNextMinute =
            (60 - now.getSeconds()) * 1000 - now.getMilliseconds();
        let intervalId;
        const timeoutId = setTimeout(() => {
            tick();
            intervalId = setInterval(tick, 60_000);
        }, Math.max(msToNextMinute, 250));
        return () => {
            clearTimeout(timeoutId);
            if (intervalId) clearInterval(intervalId);
        };
        // Intentionally mount-once: first tick aligns to the minute boundary.
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, []);
    return now;
}

const WEEKDAY_SHORT = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

const KIND_TYPE = {
    lecture: 'LEC',
    tutorial: 'TUT',
    lab: 'LAB',
};

/** First hall + "+…" when multi-venue (full list stays in title). */
function shortHall(loc) {
    if (!loc) return '';
    const parts = String(loc)
        .split(/\s*,\s*/)
        .map((s) => s.trim())
        .filter(Boolean);
    if (parts.length <= 1) return String(loc).trim();
    return `${parts[0]}+…`;
}

const TYPE_LABELS = {
    quiz: 'Quiz',
    deadline: 'Deadline',
    exam: 'Exam',
    'extra-class': 'Extra class',
    presentation: 'Presentation',
    others: 'Others',
    other: 'Others',
};

function formatHour(h) {
    const suffix = h >= 12 ? 'PM' : 'AM';
    const hh = h === 0 ? 12 : h > 12 ? h - 12 : h;
    return `${hh} ${suffix}`;
}

function formatTime(t) {
    if (!t || t.length !== 4) return '';
    return `${t.substring(0, 2)}:${t.substring(2, 4)}`;
}

function hourOffset(start) {
    const hour = parseInt(start.substring(0, 2), 10);
    const minute = parseInt(start.substring(2, 4), 10);
    return hour - START_HOUR + minute / 60;
}

function durationHours(start, end) {
    const startHour = parseInt(start.substring(0, 2), 10);
    const startMinute = parseInt(start.substring(2, 4), 10);
    const endHour = parseInt(end.substring(0, 2), 10);
    const endMinute = parseInt(end.substring(2, 4), 10);
    return endHour - startHour + (endMinute - startMinute) / 60;
}

function rowMultiple(n) {
    return `calc(var(--tt-row) * ${n})`;
}

function colLeft(index) {
    return `calc(100% / ${COLS} * ${index})`;
}

function colWidth() {
    return `calc(100% / ${COLS} - (2 * var(--tt-block-inset)))`;
}

function toDecimalHour(t) {
    const h = parseInt(t.substring(0, 2), 10);
    const m = parseInt(t.substring(2, 4), 10);
    return h + m / 60;
}

function eventTiming(evt) {
    if (evt.schedule === 'timed' && evt.start && evt.end) {
        return { start: evt.start, end: evt.end, allDay: false };
    }
    if (evt.schedule === 'at' && evt.time) {
        const h = parseInt(evt.time.slice(0, 2), 10);
        const m = evt.time.slice(2, 4);
        let endH = h + 1;
        let endM = m;
        if (endH >= END_HOUR) {
            endH = END_HOUR;
            endM = '00';
        }
        return {
            start: evt.time,
            end: `${String(endH).padStart(2, '0')}${endM}`,
            allDay: false,
        };
    }
    return { allDay: true };
}

function WeekBlock({ item }) {
    const { colIdx, start, end, compact, className, title, body, sub, loc, onClick, cancelled } = item;
    const span = durationHours(start, end);
    const hall = shortHall(loc);
    // ≤1h blocks can't fit four lines without clipping glyphs — fold LH into type.
    const short = span < 1.25;
    const typeLine = short && hall ? (sub ? `${sub} · ${hall}` : hall) : sub;
    const showLoc = Boolean(hall) && !short && !compact;

    return (
        <div
            className={
                `tt-block ${className}` +
                (cancelled ? ' tt-block--cancelled' : '') +
                (compact ? ' tt-block--compact' : '') +
                (onClick ? ' tt-block--btn' : '')
            }
            style={{
                top: rowMultiple(hourOffset(start)),
                height: rowMultiple(Math.max(span, 0.5)),
                left: colLeft(colIdx),
                width: colWidth(),
            }}
            title={title}
            aria-label={onClick ? title : undefined}
            role={onClick ? 'button' : undefined}
            tabIndex={onClick ? 0 : undefined}
            onClick={onClick}
            onKeyDown={
                onClick
                    ? (e) => {
                          if (e.key === 'Enter' || e.key === ' ') {
                              e.preventDefault();
                              onClick(e);
                          }
                      }
                    : undefined
            }
        >
            <div className="tt-block__body">
                <span className="tt-block__code">{body}</span>
                {cancelled ? (
                    <span className="tt-block__type">(cancelled)</span>
                ) : typeLine ? (
                    <span className="tt-block__type">{typeLine}</span>
                ) : null}
                <span className="tt-block__time mono">
                    {formatTime(start)}–{formatTime(end)}
                </span>
            </div>
            {showLoc ? <div className="tt-block__loc">{hall}</div> : null}
        </div>
    );
}

function AllDayPill({ evt, onClick }) {
    const label = evt.isPersonal
        ? evt.title
        : `${evt.courseCode ? `${evt.courseCode} · ` : ''}${evt.title}`;
    const schedule = formatEventSchedule(evt);
    const ariaLabel = schedule ? `${label}, ${schedule}` : `${label}, all day`;
    return (
        <button
            type="button"
            className={
                'tt__allday-pill' +
                (evt.isPersonal ? ' tt__allday-pill--personal' : ` tt__allday-pill--${evt.type}`)
            }
            onClick={onClick}
            aria-label={ariaLabel}
            title={schedule || 'All day'}
        >
            {label}
        </button>
    );
}

function isExamPeriod(name) {
    return /examination/i.test(name || '');
}

function academicHeadNote(academic) {
    switch (academic.type) {
        case 'holiday':
            return { text: academic.name, variant: 'holiday' };
        case 'swapped':
            return { text: `→ ${academic.effectiveDay} TT`, variant: 'swap' };
        case 'break':
            return {
                text: academic.name,
                variant: isExamPeriod(academic.name) ? 'exam' : 'break',
            };
        case 'weekend':
            return { text: 'Weekend', variant: 'weekend' };
        case 'before-term':
            return { text: 'Before term', variant: 'break' };
        case 'after-term':
            return { text: 'After term', variant: 'break' };
        default:
            return null;
    }
}

function CalendarWeekGrid({
    weekDates,
    classesByDate,
    eventsByDate,
    cancellationsByKey,
    showClasses,
    todayKey,
    fmtFull,
    openDayView,
    openEdit,
}) {
    const now = useNow();
    const scrollRef = useRef(null);
    const stickyHeadRef = useRef(null);
    const didInitialScrollRef = useRef(false);
    // Keep initial viewport state aligned with current time before layout measurement.
    const [viewport, setViewport] = useState(() => {
        const initialNow = new Date();
        const initialNowHour = initialNow.getHours() + initialNow.getMinutes() / 60;
        const initialViewportHeight = 600;
        const initialHeadHeight = 56;
        const initialVisibleHours = (initialViewportHeight - initialHeadHeight) / ROW_HEIGHT;
        const initialTargetHour = Math.max(
            0,
            Math.min(END_HOUR - initialVisibleHours, initialNowHour - initialVisibleHours * 0.35),
        );
        return {
            scrollTop: initialTargetHour * ROW_HEIGHT,
            clientHeight: initialViewportHeight,
            headHeight: initialHeadHeight,
        };
    });

    const syncViewport = useCallback(() => {
        const el = scrollRef.current;
        if (!el) return;
        const headHeight = stickyHeadRef.current ? stickyHeadRef.current.offsetHeight : 56;
        setViewport((prev) => {
            if (
                prev.scrollTop === el.scrollTop &&
                prev.clientHeight === el.clientHeight &&
                prev.headHeight === headHeight
            ) {
                return prev;
            }
            return {
                scrollTop: el.scrollTop,
                clientHeight: el.clientHeight,
                headHeight,
            };
        });
    }, []);

    useLayoutEffect(() => {
        const el = scrollRef.current;
        if (!el || didInitialScrollRef.current) return;
        didInitialScrollRef.current = true;
        const headHeight = stickyHeadRef.current ? stickyHeadRef.current.offsetHeight : 56;
        const visibleHeight = Math.max(0, el.clientHeight - headHeight);
        const visibleHours = visibleHeight / ROW_HEIGHT;
        const current = new Date();
        const nowHour = current.getHours() + current.getMinutes() / 60;
        const targetHour = Math.max(
            0,
            Math.min(END_HOUR - visibleHours, nowHour - visibleHours * 0.35),
        );
        el.scrollTop = Math.max(0, targetHour * ROW_HEIGHT);
        syncViewport();
    }, [syncViewport]);

    useEffect(() => {
        const el = scrollRef.current;
        if (!el) return undefined;
        window.addEventListener('resize', syncViewport);
        return () => window.removeEventListener('resize', syncViewport);
    }, [syncViewport]);

    const columns = useMemo(
        () =>
            weekDates.map((date, colIdx) => {
                const key = formatDateKey(date);
                const academic = getAcademicDay(date);
                const classes =
                    showClasses && academic.hasClasses
                        ? classesByDate.get(key) || []
                        : [];
                const events = eventsByDate.get(key) || [];
                const timed = [];
                const allDay = [];

                for (const s of classes) {
                    const kindLabel = KIND_TYPE[s.kind] || s.kindLabel;
                    const loc = (s.location || '').trim();
                    const cancelKey = [
                        key,
                        String(s.courseCode || '').toUpperCase(),
                        s.kind,
                        s.start,
                        s.end,
                    ].join('|');
                    const cancelled = Boolean(
                        cancellationsByKey && cancellationsByKey.get(cancelKey),
                    );
                    timed.push({
                        // s.id has no date — the same class repeats across columns
                        // (e.g. Tue/Wed/Fri), so scope the React key to this date or
                        // duplicate keys orphan stale blocks on week/toggle changes.
                        id: `c-${key}-${s.id}`,
                        kind: 'class',
                        colIdx,
                        start: s.start,
                        end: s.end,
                        className: cancelled
                            ? 'tt-block--cancelled'
                            : `tt-block--${s.kind}`,
                        body: s.courseCode,
                        sub: cancelled ? '(cancelled)' : kindLabel,
                        loc: cancelled ? '' : loc,
                        cancelled,
                        title: cancelled
                            ? `${s.courseCode} ${kindLabel} — cancelled`
                            : `${s.courseCode} ${kindLabel} — ${formatTime(s.start)} to ${formatTime(s.end)}${loc ? ` · ${loc}` : ''}`,
                        onClick: (e) => {
                            e.stopPropagation();
                            openDayView(key, date);
                        },
                    });
                }

                for (const evt of events) {
                    const timing = eventTiming(evt);
                    const dayCtx = { dateKey: key, label: fmtFull(date) };
                    if (timing.allDay) {
                        allDay.push({
                            evt,
                            onClick: (e) => {
                                e.stopPropagation();
                                openEdit(evt, dayCtx);
                            },
                        });
                    } else {
                        const span = durationHours(timing.start, timing.end);
                        timed.push({
                            id: `e-${evt.id}`,
                            kind: 'event',
                            colIdx,
                            start: timing.start,
                            end: timing.end,
                            compact: span < 0.75,
                            className: evt.isPersonal
                                ? 'tt-block--personal'
                                : `tt-block--event tt-block--event-${evt.type}`,
                            body: evt.isPersonal ? 'You' : evt.courseCode || evt.title,
                            sub: evt.isPersonal
                                ? evt.title
                                : `${TYPE_LABELS[evt.type] || evt.type} · ${evt.title}`,
                            title: `${evt.title}${formatEventSchedule(evt) ? ` (${formatEventSchedule(evt)})` : ''}`,
                            onClick: (e) => {
                                e.stopPropagation();
                                openEdit(evt, dayCtx);
                            },
                        });
                    }
                }

                timed.sort((a, b) =>
                    a.start < b.start ? -1 : a.start > b.start ? 1 : 0
                );

                const isExamBreak =
                    academic.type === 'break' && isExamPeriod(academic.name);

                return {
                    date,
                    key,
                    colIdx,
                    academic,
                    headNote: academicHeadNote(academic),
                    isToday: key === todayKey,
                    isWeekend: academic.type === 'weekend',
                    isExamBreak,
                    timed,
                    allDay,
                    dow: WEEKDAY_SHORT[colIdx],
                };
            }),
        [
            weekDates,
            classesByDate,
            eventsByDate,
            cancellationsByKey,
            showClasses,
            todayKey,
            fmtFull,
            openEdit,
            openDayView,
        ]
    );

    const hasAnyTimed = columns.some((c) => c.timed.length > 0);
    const hasAnyAllDay = columns.some((c) => c.allDay.length > 0);
    const hasAnyHeadNote = columns.some((c) => c.headNote);

    useLayoutEffect(() => {
        syncViewport();
    }, [hasAnyAllDay, hasAnyHeadNote, syncViewport]);

    const offscreen = useMemo(() => {
        const visibleTopHour = viewport.scrollTop / ROW_HEIGHT;
        const visibleBottomHour =
            (viewport.scrollTop + Math.max(0, viewport.clientHeight - viewport.headHeight)) /
            ROW_HEIGHT;
        let earlyCount = 0;
        let earliest = null;
        let lateCount = 0;
        let earliestLate = null;

        for (const col of columns) {
            for (const item of col.timed) {
                const startH = toDecimalHour(item.start);
                const endH = toDecimalHour(item.end);
                if (endH <= visibleTopHour + 0.1) {
                    earlyCount += 1;
                    if (!earliest || item.start < earliest) earliest = item.start;
                } else if (startH >= visibleBottomHour - 0.1) {
                    lateCount += 1;
                    if (!earliestLate || item.start < earliestLate) earliestLate = item.start;
                }
            }
        }
        return { earlyCount, earliest, lateCount, earliestLate };
    }, [columns, viewport]);

    const scrollToTime = useCallback((hhmm) => {
        const el = scrollRef.current;
        if (!el) return;
        const targetHour = Math.max(0, toDecimalHour(hhmm) - 0.35);
        el.scrollTo({ top: targetHour * ROW_HEIGHT, behavior: 'smooth' });
    }, []);

    const scrollToLate = useCallback(() => {
        const el = scrollRef.current;
        if (!el || !offscreen.earliestLate) return;
        const visibleHours = Math.max(
            2,
            (el.clientHeight - (stickyHeadRef.current?.offsetHeight || 56)) / ROW_HEIGHT,
        );
        const targetHour = Math.max(
            0,
            toDecimalHour(offscreen.earliestLate) - visibleHours + 1.5,
        );
        el.scrollTo({ top: targetHour * ROW_HEIGHT, behavior: 'smooth' });
    }, [offscreen.earliestLate]);

    const nowLine = useMemo(() => {
        const todayCol = columns.find((c) => c.isToday);
        if (!todayCol) return null;
        const hour = now.getHours();
        const minute = now.getMinutes();
        const offset = hour - START_HOUR + minute / 60;
        if (offset < 0 || offset > HOURS.length) return null;
        const hh = String(hour).padStart(2, '0');
        const mm = String(minute).padStart(2, '0');
        return {
            offset,
            colIdx: todayCol.colIdx,
            label: `Current time ${hh}:${mm}`,
        };
    }, [columns, now]);

    return (
        <div className="tt-cal-shell">
            {offscreen.earlyCount > 0 && (
                <button
                    type="button"
                    className="tt-cal-jump tt-cal-jump--top"
                    style={{ top: viewport.headHeight + 8 }}
                    onClick={() => scrollToTime(offscreen.earliest)}
                >
                    ↑ {offscreen.earlyCount} earlier · {formatTime(offscreen.earliest)}
                </button>
            )}
            <div
                ref={scrollRef}
                className="tt-scroll tt-scroll--cal-week"
                onScroll={syncViewport}
            >
                <div
                    className={
                        'tt tt--cal-week' +
                        (hasAnyHeadNote ? ' tt--cal-week-has-notes' : '') +
                        (hasAnyAllDay ? ' tt--cal-week-has-allday' : '')
                    }
                >
                    <div ref={stickyHeadRef} className="tt__cal-sticky-head">
                        <div className="tt__hour-pad tt__hour-pad--cal tt__cal-corner" aria-hidden="true" />

                        <div className="tt__days tt__cal-days">
                                {columns.map((col) => {
                                    const headClass =
                                        'tt__day-head tt__day-head--cal' +
                                        (col.isToday ? ' is-today' : '') +
                                        (col.isWeekend ? ' is-weekend' : '') +
                                        (col.academic.type === 'holiday' ? ' is-holiday' : '') +
                                        (col.isExamBreak ? ' is-exam' : '') +
                                        (col.academic.type === 'break' && !col.isExamBreak
                                            ? ' is-break'
                                            : '') +
                                        (col.academic.type === 'swapped' ? ' is-swap' : '');

                                    const headTitle =
                                        col.academic.type !== 'normal'
                                            ? col.academic.type === 'swapped'
                                                ? `${col.academic.weekday} runs as ${col.academic.effectiveDay} timetable`
                                                : col.academic.name
                                            : undefined;

                                    return (
                                        <div
                                            key={col.key}
                                            className={headClass}
                                            title={headTitle}
                                        >
                                            <div className="tt__day-head-top">
                                                <button
                                                    type="button"
                                                    className="tt__day-head-btn"
                                                    data-cal-day={col.key}
                                                    onClick={() => openDayView(col.key, col.date)}
                                                    aria-label={`View ${fmtFull(col.date)}`}
                                                >
                                                    <span className="tt__day-abbr">{col.dow}</span>
                                                    <span className="tt__day-date tnum">{col.date.getDate()}</span>
                                                </button>
                                                <button
                                                    type="button"
                                                    className="tt__day-add"
                                                    data-cal-day={col.key}
                                                    onClick={() => openDayView(col.key, col.date)}
                                                    aria-label={`Add event on ${fmtFull(col.date)}`}
                                                >
                                                    +
                                                </button>
                                            </div>
                                            {col.headNote ? (
                                                <div
                                                    className={
                                                        'tt__day-note tt__day-note--' + col.headNote.variant
                                                    }
                                                    title={col.headNote.text}
                                                >
                                                    {col.headNote.text}
                                                </div>
                                            ) : null}
                                        </div>
                                    );
                                })}
                        </div>

                        {hasAnyAllDay && (
                            <>
                                <div className="tt__allday-pad" aria-hidden="true" />
                                <div className="tt__allday" aria-label="All-day events">
                                    {columns.map((col) => (
                                        <div key={col.key} className="tt__allday-col">
                                            {col.allDay.map(({ evt, onClick }) => (
                                                <AllDayPill key={evt.id} evt={evt} onClick={onClick} />
                                            ))}
                                        </div>
                                    ))}
                                </div>
                            </>
                        )}
                    </div>

                    <div className="tt__hours tt__cal-hours">
                        {HOURS.map((h) => (
                            <div
                                key={h}
                                className={
                                    'tt__hour' +
                                    (h === START_HOUR ? ' tt__hour--first' : '') +
                                    (h < FOCUS_HOUR || h >= LATE_QUIET_HOUR ? ' tt__hour--quiet' : '')
                                }
                            >
                                <span>{formatHour(h)}</span>
                            </div>
                        ))}
                    </div>

                    <div className="tt__plot tt__cal-plot">
                            <div
                                className="tt__quiet tt__quiet--early"
                                style={{ top: 0, height: rowMultiple(FOCUS_HOUR) }}
                                aria-hidden="true"
                            />
                            <div
                                className="tt__quiet tt__quiet--late"
                                style={{
                                    top: rowMultiple(LATE_QUIET_HOUR),
                                    height: rowMultiple(END_HOUR - LATE_QUIET_HOUR),
                                }}
                                aria-hidden="true"
                            />
                            <div className="tt__lines" aria-hidden="true">
                                {HOURS.map((h, i) => (
                                    <div
                                        key={h}
                                        className={
                                            'tt__hline' +
                                            (i === 0 ? ' tt__hline--first' : '') +
                                            (h === FOCUS_HOUR ? ' tt__hline--day-start' : '')
                                        }
                                    />
                                ))}
                            </div>
                            <div className="tt__cols" aria-hidden="true">
                                {columns.map((col) => (
                                    <div key={col.key} className="tt__col" />
                                ))}
                            </div>

                            {columns.map((col) => (
                                    <button
                                        key={`tap-${col.key}`}
                                        type="button"
                                        className="tt__col-tap"
                                        data-cal-day={col.key}
                                        style={{ left: colLeft(col.colIdx), width: `calc(100% / ${COLS})` }}
                                        onClick={() => openDayView(col.key, col.date)}
                                        aria-label={`View ${fmtFull(col.date)}`}
                                    />
                            ))}

                            {columns.flatMap((col) =>
                                col.timed.map((item) => (
                                    <WeekBlock key={item.id} item={item} />
                                ))
                            )}

                            {nowLine && (
                                <div
                                    className="tt__now"
                                    style={{
                                        top: rowMultiple(nowLine.offset),
                                        left: colLeft(nowLine.colIdx),
                                        width: `calc(100% / ${COLS})`,
                                    }}
                                    aria-hidden="true"
                                    title={nowLine.label}
                                >
                                    <span className="tt__now-dot" />
                                    <span className="tt__now-line" />
                                </div>
                            )}

                            {!hasAnyTimed && !hasAnyAllDay && (
                                <div className="tt__empty tt__empty--cal-week">
                                    <div className="eyebrow">Nothing this week</div>
                                    <p>Click a day header or + to add an event.</p>
                                </div>
                            )}
                    </div>
                </div>
            </div>
            {offscreen.lateCount > 0 && (
                <button
                    type="button"
                    className="tt-cal-jump tt-cal-jump--bottom"
                    onClick={scrollToLate}
                >
                    ↓ {offscreen.lateCount} later · {formatTime(offscreen.earliestLate)}
                </button>
            )}
        </div>
    );
}

export default memo(CalendarWeekGrid);
