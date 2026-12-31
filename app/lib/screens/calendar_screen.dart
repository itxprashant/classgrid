import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../api/api_client.dart';
import '../api/calendar_events_api.dart';
import '../api/cancelled_classes_api.dart';
import '../api/personal_events_api.dart';
import '../api/planner_api.dart';
import '../core/calendar_events.dart';
import '../core/planner_classes.dart';
import '../core/semester_schedule.dart';
import '../models/academic_day.dart';
import '../models/calendar_event.dart';
import '../models/cancelled_class.dart';
import '../models/plan.dart';
import '../state/auth_provider.dart';
import '../state/catalog_provider.dart';
import '../state/planner_store.dart';
import '../storage/local_store.dart';
import '../theme/academic_day_colors.dart';
import '../theme/app_palette_scope.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../core/reminder_schedule.dart';
import '../storage/reminder_store.dart';
import '../widgets/academic_calendar_sheet.dart';
import '../widgets/calendar_week_grid.dart';
import '../widgets/common.dart';
import '../widgets/event_form_sheet.dart';
import '../widgets/reminder_toggle.dart';
import '../widgets/sheet_scaffold.dart';

enum _CalendarViewMode { month, week }

class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key});

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  late DateTime _month; // first day of the visible month
  late DateTime _weekAnchor; // any day in the visible week
  _CalendarViewMode _viewMode = _CalendarViewMode.week;
  int _slideDirection = 1; // 1 = forward, -1 = back (for slide animation)
  double? _weekScrollOffset;
  double _periodSwipeDx = 0;
  List<CalendarEvent> _shared = [];
  List<CalendarEvent> _personal = [];
  List<CancelledClass> _cancellations = [];
  List<String> _enrolledCodes = [];
  bool _loading = false;
  bool _showClasses = true;
  bool _showCancelledClasses = true;
  String? _error;
  bool _enrolledFetchFailed = false;
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _month = DateTime(now.year, now.month, 1);
    _weekAnchor = DateTime(now.year, now.month, now.day);
  }

  Future<void> _persistDisplayPrefs() async {
    await context.read<LocalStore>().saveCalendarDisplayPrefs(
          showClasses: _showClasses,
          showCancelledClasses: _showCancelledClasses,
        );
  }

  Map<String, List<PlannerClass>> _visibleClassesByDate(
    Map<String, List<PlannerClass>> classesByDate,
    Map<String, CancelledClass> cancellationsByKey,
  ) {
    if (_showCancelledClasses) return classesByDate;
    final map = <String, List<PlannerClass>>{};
    for (final entry in classesByDate.entries) {
      final filtered = entry.value.where((c) {
        final key = cancellationMatchKey(
          date: entry.key,
          courseCode: c.courseCode,
          kind: c.kind,
          start: c.start,
          end: c.end,
        );
        return !cancellationsByKey.containsKey(key);
      }).toList();
      if (filtered.isNotEmpty) map[entry.key] = filtered;
    }
    return map;
  }

  DateTime _startOfWeek(DateTime date) {
    final d = DateTime(date.year, date.month, date.day);
    final offset = (d.weekday - DateTime.monday) % 7;
    return d.subtract(Duration(days: offset));
  }

  List<DateTime> _weekDates() {
    final start = _startOfWeek(_weekAnchor);
    return List.generate(7, (i) => start.add(Duration(days: i)));
  }

  List<DateTime> _visibleDays() =>
      _viewMode == _CalendarViewMode.week ? _weekDates() : _gridDays();

  String _fmtWeekRange(DateTime start, DateTime end) {
    final sameMonth = start.month == end.month && start.year == end.year;
    final startStr = DateFormat('d MMM').format(start);
    final endStr = DateFormat(sameMonth ? 'd' : 'd MMM').format(end);
    return '$startStr – $endStr';
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      final prefs = context.read<LocalStore>().loadCalendarDisplayPrefs();
      _showClasses = prefs.showClasses;
      _showCancelledClasses = prefs.showCancelledClasses;
      _reload();
    }
  }

  List<DateTime> _gridDaysFor(DateTime month) {
    // Monday-first grid with leading/trailing padding to fill whole weeks.
    final first = DateTime(month.year, month.month, 1);
    final lead = (first.weekday - DateTime.monday) % 7; // 0..6
    final start = first.subtract(Duration(days: lead));
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final totalCells = (((lead + daysInMonth) / 7).ceil()) * 7;
    return List.generate(totalCells, (i) => start.add(Duration(days: i)));
  }

  List<DateTime> _gridDays() => _gridDaysFor(_month);

  Future<void> _reload({bool showProgress = true}) async {
    final days = _visibleDays();
    final from = formatDateKey(days.first);
    final to = formatDateKey(days.last);

    setState(() {
      if (showProgress) _loading = true;
      _error = null;
    });

    final auth = context.read<AuthProvider>();
    final planner = context.read<PlannerStore>();
    final apiClient = context.read<ApiClient>();
    final sharedApi = context.read<CalendarEventsApi>();
    final cancelledApi = context.read<CancelledClassesApi>();
    final personalApi = context.read<PersonalEventsApi>();
    final localStore = context.read<LocalStore>();

    try {
      // Enrolled codes (logged-in only), to widen the shared-event filter.
      if (auth.isLoggedIn && _enrolledCodes.isEmpty) {
        try {
          _enrolledCodes = await PlannerApi(apiClient).fetchEnrolledCourses();
          _enrolledFetchFailed = false;
        } catch (_) {
          _enrolledFetchFailed = true;
        }
      }
      final plannerCodes =
          planner.selectedCourses.map((c) => c.courseCode).toList();
      final filterCodes = {...plannerCodes, ..._enrolledCodes}.toList();

      // Shared events: pass planner + enrolled codes. When logged in with an
      // empty local filter, still call the API — the server merges enrollments
      // from the session. Skip only for guests with no planner courses (avoids
      // an unfiltered / full-catalog fetch).
      List<CalendarEvent> shared = [];
      List<CancelledClass> cancellations = [];
      if (filterCodes.isNotEmpty || auth.isLoggedIn) {
        final results = await Future.wait([
          sharedApi.fetchEvents(from: from, to: to, courses: filterCodes),
          cancelledApi.fetchCancelledClasses(
            from: from,
            to: to,
            courses: filterCodes,
          ),
        ]);
        shared = results[0] as List<CalendarEvent>;
        cancellations = results[1] as List<CancelledClass>;
      }

      // Personal events: API when logged in, local store for guests.
      List<CalendarEvent> personal;
      if (auth.isLoggedIn) {
        personal = await personalApi.fetchPersonalEvents(from: from, to: to);
      } else {
        personal = localStore.loadLocalPersonalEvents(from: from, to: to);
      }

      if (!mounted) return;
      setState(() {
        _shared = shared;
        _personal = personal;
        _cancellations = cancellations;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e is ApiException ? e.message : 'Could not load events';
      });
    }
  }

  Map<String, CancelledClass> _cancellationsByKey() =>
      indexCancellations(_cancellations);

  void _changeMonth(int delta) {
    if (delta == 0) return;
    setState(() {
      _slideDirection = delta > 0 ? 1 : -1;
      _month = DateTime(_month.year, _month.month + delta, 1);
    });
    _reload(showProgress: false);
  }

  void _changePeriod(int delta) {
    if (delta == 0) return;
    if (_viewMode == _CalendarViewMode.week) {
      setState(() {
        _slideDirection = delta > 0 ? 1 : -1;
        _weekAnchor = _startOfWeek(_weekAnchor).add(Duration(days: 7 * delta));
      });
      _reload(showProgress: false);
      return;
    }
    _changeMonth(delta);
  }

  void _goToday() {
    final now = DateTime.now();
    setState(() {
      _weekAnchor = DateTime(now.year, now.month, now.day);
      _month = DateTime(now.year, now.month, 1);
    });
    _reload(showProgress: false);
  }

  void _switchView(_CalendarViewMode mode) {
    if (mode == _viewMode) return;
    if (mode == _CalendarViewMode.week) {
      final now = DateTime.now();
      final inMonth = now.year == _month.year && now.month == _month.month;
      setState(() {
        _weekAnchor = inMonth
            ? DateTime(now.year, now.month, now.day)
            : DateTime(_month.year, _month.month, 1);
        _viewMode = mode;
      });
    } else {
      final rep = _startOfWeek(_weekAnchor).add(const Duration(days: 3));
      setState(() {
        _month = DateTime(rep.year, rep.month, 1);
        _viewMode = mode;
      });
    }
    _reload(showProgress: false);
  }

  void _onPeriodSwipeEnd(DragEndDetails details) {
    const minDragPx = 56.0;
    const velocityThreshold = 350.0;
    final v = details.primaryVelocity ?? 0;
    if (_periodSwipeDx <= -minDragPx || v < -velocityThreshold) {
      _changePeriod(1);
    } else if (_periodSwipeDx >= minDragPx || v > velocityThreshold) {
      _changePeriod(-1);
    }
    _periodSwipeDx = 0;
  }

  Map<String, List<CalendarEvent>> _eventsByDate() {
    final map = <String, List<CalendarEvent>>{};
    for (final e in [..._shared, ..._personal]) {
      (map[e.date] ??= []).add(e);
    }
    return map;
  }

  List<CourseOption> _courseOptions() {
    final planner = context.read<PlannerStore>();
    final catalog = context.read<CatalogProvider>();
    if (planner.selectedCourses.isNotEmpty) {
      return planner.selectedCourses
          .map((c) => CourseOption(c.courseCode, c.courseName))
          .toList();
    }
    return catalog.courses
        .map((c) => CourseOption(c.courseCode, c.courseName))
        .toList();
  }

  Future<void> _onDayTap(DateTime day) async {
    final dateKey = formatDateKey(day);
    final events = List<CalendarEvent>.from(_eventsByDate()[dateKey] ?? const []);
    events.sort((a, b) {
      if (a.isPersonal != b.isPersonal) return a.isPersonal ? 1 : -1;
      return a.title.compareTo(b.title);
    });

    final planner = context.read<PlannerStore>();
    final catalog = context.read<CatalogProvider>();
    // Same catalog hall enrichment as the week grid — day sheet used raw plan
    // courses before, so venues were often missing for stale saved plans.
    // Respect Configure → Show classes (cancelled still listed so undo works).
    final classes = _showClasses
        ? getClassesForDate(
            day,
            catalog.enrichSelectedCourses(planner.selectedCourses),
            planner.timetableData,
          )
        : const <PlannerClass>[];
    final academic = getAcademicDay(day);
    final cancellations = Map<String, CancelledClass>.from(_cancellationsByKey());

    final isQuiet = events.isEmpty && classes.isEmpty && !academic.hasClasses;
    final sheetTitle = isQuiet
        ? 'Quiet day'
        : [
            if (classes.isNotEmpty)
              '${classes.length} class${classes.length == 1 ? '' : 'es'}',
            if (events.isNotEmpty)
              '${events.length} event${events.length == 1 ? '' : 's'}',
          ].join(' · ');
    final sheetEyebrow = DateFormat('EEE d').format(day).toUpperCase();

    if (!mounted) return;
    final action = await SheetScaffold.show<_DayDialogResult>(
      context: context,
      child: SheetScaffold(
        title: sheetTitle.isEmpty ? DateFormat('EEEE, d MMMM').format(day) : sheetTitle,
        eyebrow: sheetEyebrow,
        body: _DayEventsSheetBody(
          day: day,
          academic: academic,
          events: events,
          classes: classes,
          initialCancellations: cancellations,
        ),
        primaryAction: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton.icon(
              onPressed: () => Navigator.pop(context, _DayDialogAdd('shared')),
              icon: Icon(Icons.calendar_today_outlined, size: 18, color: T.accentInk),
              label: Text(
                'Add course event…',
                style: AppText.sans(size: T.fs14, color: T.ink2),
              ),
              style: TextButton.styleFrom(
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              ),
            ),
            TextButton.icon(
              onPressed: () => Navigator.pop(context, _DayDialogAdd('personal')),
              icon: Icon(Icons.person_outline, size: 18, color: T.labInk),
              label: Text(
                'Add personal event…',
                style: AppText.sans(size: T.fs14, color: T.labInk),
              ),
              style: TextButton.styleFrom(
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              ),
            ),
          ],
        ),
      ),
    );
    // Refresh so cancel/uncancel from the sheet is reflected on the grid.
    if (mounted) await _reload(showProgress: false);
    if (action == null || !mounted) return;

    switch (action) {
      case _DayDialogEdit(:final event):
        await _openForm(EventDraft.fromEvent(event));
      case _DayDialogAdd(:final mode):
        await _openForm(EventDraft.empty(
          dateKey,
          mode: mode,
          defaultCourseCode: mode == 'shared'
              ? (_courseOptions().isNotEmpty ? _courseOptions().first.courseCode : '')
              : '',
        ));
    }
  }

  Future<void> _openForm(EventDraft draft) async {
    final auth = context.read<AuthProvider>();
    final result = await EventFormSheet.show(
      context,
      draft: draft,
      courseOptions: _courseOptions(),
      canWrite: auth.isLoggedIn,
    );
    if (result == null || !mounted) return;

    // Shared events require login; guests can keep personal events locally.
    if (!draft.isPersonal && !auth.isLoggedIn) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sign in with IITD to add course events.')),
      );
      return;
    }

    final sharedApi = context.read<CalendarEventsApi>();
    final personalApi = context.read<PersonalEventsApi>();
    final localStore = context.read<LocalStore>();
    final payload = draftPayload(result.draft);

    try {
      if (result.action == EventFormAction.delete && result.draft.id != null) {
        if (result.draft.isPersonal) {
          if (auth.isLoggedIn) {
            await personalApi.removePersonalEvent(result.draft.id!);
          } else {
            await localStore.deleteLocalPersonalEvent(result.draft.id!);
          }
        } else {
          await sharedApi.removeEvent(result.draft.id!);
        }
      } else if (result.draft.isPersonal) {
        if (auth.isLoggedIn) {
          if (result.draft.id != null) {
            await personalApi.patchPersonalEvent(result.draft.id!, payload);
          } else {
            await personalApi.createPersonalEvent(payload);
          }
        } else {
          final event = CalendarEvent.fromJson({...payload, 'isPersonal': true});
          if (result.draft.id != null) {
            await localStore.updateLocalPersonalEvent(result.draft.id!, event);
          } else {
            await localStore.addLocalPersonalEvent(event);
          }
        }
      } else {
        if (result.draft.id != null) {
          await sharedApi.patchEvent(result.draft.id!, payload);
        } else {
          await sharedApi.createEvent(payload);
        }
      }
      await _reload(showProgress: false);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save: ${e is ApiException ? e.message : e}')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    AppPaletteScope.watch(context);
    final planner = context.watch<PlannerStore>();
    final catalog = context.watch<CatalogProvider>();
    final byDate = _eventsByDate();
    final cancellationsByKey = _cancellationsByKey();
    final days = _visibleDays();
    final weekDates = _weekDates();
    final includePlannerClasses = _showClasses;
    final planCourses = includePlannerClasses
        ? catalog.enrichSelectedCourses(planner.selectedCourses)
        : const <SelectedCourse>[];
    final classesByDate = includePlannerClasses
        ? buildClassesByDate(days, planCourses, planner.timetableData)
        : const <String, List<PlannerClass>>{};
    final visibleClassesByDate =
        _visibleClassesByDate(classesByDate, cancellationsByKey);
    final periodKey = _viewMode == _CalendarViewMode.week
        ? '${weekDates.first.year}-${weekDates.first.month}-${weekDates.first.day}'
        : '${_month.year}-${_month.month}';
    final headerTitle = _viewMode == _CalendarViewMode.week
        ? _fmtWeekRange(weekDates.first, weekDates.last)
        : DateFormat('MMMM yyyy').format(_month);

    return RefreshIndicator(
      onRefresh: () => _reload(showProgress: false),
      child: ListView(
        children: [
          PageHeader(
            eyebrow: 'Calendar',
            title: headerTitle,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  onPressed: () => _changePeriod(-1),
                  icon: const Icon(Icons.chevron_left),
                ),
                IconButton(
                  onPressed: () => _changePeriod(1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: Wrap(spacing: 8, children: [
                    _legendDot('Course', AcademicDayColors.legendDot('course')),
                    _legendDot('Personal', AcademicDayColors.legendDot('personal')),
                    _legendDot('Holiday', AcademicDayColors.legendDot('holiday')),
                  ]),
                ),
                TextButton.icon(
                  onPressed: () => AcademicCalendarSheet.show(context),
                  icon: const Icon(Icons.event_note_outlined, size: 18),
                  label: const Text('Holidays'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Row(
              children: [
                Expanded(
                  child: AppSegmentedFilters<_CalendarViewMode>(
                    selected: _viewMode,
                    onChanged: _switchView,
                    segments: const [
                      AppFilterSegment(
                        value: _CalendarViewMode.week,
                        label: 'Week',
                        icon: Icons.view_week_outlined,
                      ),
                      AppFilterSegment(
                        value: _CalendarViewMode.month,
                        label: 'Month',
                        icon: Icons.calendar_month_outlined,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                PopupMenuButton<String>(
                  tooltip: 'Configure',
                  onSelected: (value) {
                    setState(() {
                      if (value == 'classes') {
                        _showClasses = !_showClasses;
                      } else if (value == 'cancelled') {
                        _showCancelledClasses = !_showCancelledClasses;
                      }
                    });
                    _persistDisplayPrefs();
                  },
                  itemBuilder: (context) => [
                    CheckedPopupMenuItem<String>(
                      value: 'classes',
                      checked: _showClasses,
                      child: Text('Show classes', style: AppText.sans(size: T.fs14)),
                    ),
                    CheckedPopupMenuItem<String>(
                      value: 'cancelled',
                      checked: _showCancelledClasses,
                      child: Text(
                        'Show cancelled classes',
                        style: AppText.sans(size: T.fs14),
                      ),
                    ),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Configure',
                          style: AppText.sans(
                            size: T.fs14,
                            color: T.ink2,
                            weight: FontWeight.w600,
                          ),
                        ),
                        Icon(Icons.arrow_drop_down, size: 20, color: T.ink3),
                      ],
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _goToday,
                  child: const Text('Today'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: T.accentTint,
                border: Border.all(color: T.accentEdge),
                borderRadius: BorderRadius.circular(T.r),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.tips_and_updates_outlined, size: 16, color: T.accentInk),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Configure your courses and lecture, tutorial, and lab timings on the Plan tab.',
                      style: AppText.sans(size: T.fs12, color: T.accentInk),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (includePlannerClasses && planner.selectedCourses.isEmpty)
            StatusBanner(
              kind: 'warn',
              text:
                  'No courses on your planner yet — add them on the Plan tab to see classes here.',
            ),
          if (_enrolledFetchFailed)
            StatusBannerWithRetry(
              kind: 'warn',
              text: 'Could not load your enrolled courses — shared events may be incomplete.',
              onClose: () => setState(() => _enrolledFetchFailed = false),
              onRetry: _reload,
            ),
          if (_error != null)
            StatusBannerWithRetry(
              kind: 'err',
              text: _error!,
              onClose: () => setState(() => _error = null),
              onRetry: _reload,
            ),
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          if (_viewMode == _CalendarViewMode.month)
            _animatedMonth(
              byDate,
              visibleClassesByDate,
              cancellationsByKey,
              periodKey,
            )
          else ...[
            const SizedBox(height: 12),
            _animatedWeek(
              byDate,
              visibleClassesByDate,
              cancellationsByKey,
              periodKey,
            ),
          ],
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _legendDot(String label, Color color) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 4),
          Text(label, style: AppText.sans(size: T.fs12, color: T.ink3)),
        ],
      );

  Widget _weekdayHeader() {
    const labels = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Row(
        children: [
          for (final l in labels)
            Expanded(
              child: Center(
                child: Text(l, style: AppText.mono(size: T.fs12, color: T.ink3)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _animatedMonth(
    Map<String, List<CalendarEvent>> byDate,
    Map<String, List<PlannerClass>> classesByDate,
    Map<String, CancelledClass> cancellationsByKey,
    String monthKey,
  ) {
    final days = _gridDays();
    return Column(
      children: [
        _weekdayHeader(),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragUpdate: (details) => _periodSwipeDx += details.delta.dx,
          onHorizontalDragEnd: _onPeriodSwipeEnd,
          onHorizontalDragCancel: () => _periodSwipeDx = 0,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 280),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeOutCubic,
            layoutBuilder: (currentChild, previousChildren) {
              return Stack(
                alignment: Alignment.topCenter,
                clipBehavior: Clip.hardEdge,
                children: [
                  ...previousChildren,
                  if (currentChild != null) currentChild,
                ],
              );
            },
            transitionBuilder: (child, animation) {
              final key = child.key as ValueKey<String>?;
              final isEntering = key?.value == monthKey;
              final dir = _slideDirection.toDouble();
              final offset = Tween<Offset>(
                begin: isEntering ? Offset(dir, 0) : Offset.zero,
                end: isEntering ? Offset.zero : Offset(-dir, 0),
              ).animate(CurvedAnimation(
                parent: animation,
                curve: Curves.easeOutCubic,
              ));
              return ClipRect(
                child: SlideTransition(position: offset, child: child),
              );
            },
            child: KeyedSubtree(
              key: ValueKey(monthKey),
              child: _monthGrid(
                days,
                _month,
                byDate,
                classesByDate,
                cancellationsByKey,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _animatedWeek(
    Map<String, List<CalendarEvent>> byDate,
    Map<String, List<PlannerClass>> classesByDate,
    Map<String, CancelledClass> cancellationsByKey,
    String weekKey,
  ) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: (details) => _periodSwipeDx += details.delta.dx,
      onHorizontalDragEnd: _onPeriodSwipeEnd,
      onHorizontalDragCancel: () => _periodSwipeDx = 0,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 280),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeOutCubic,
        layoutBuilder: (currentChild, previousChildren) {
          return Stack(
            alignment: Alignment.topCenter,
            clipBehavior: Clip.hardEdge,
            children: [
              ...previousChildren,
              if (currentChild != null) currentChild,
            ],
          );
        },
        transitionBuilder: (child, animation) {
          final key = child.key as ValueKey<String>?;
          final isEntering = key?.value == weekKey;
          final dir = _slideDirection.toDouble();
          final offset = Tween<Offset>(
            begin: isEntering ? Offset(dir, 0) : Offset.zero,
            end: isEntering ? Offset.zero : Offset(-dir, 0),
          ).animate(CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          ));
          return ClipRect(
            child: SlideTransition(position: offset, child: child),
          );
        },
        child: KeyedSubtree(
          key: ValueKey(weekKey),
          child: CalendarWeekGrid(
            weekDates: _weekDates(),
            classesByDate: classesByDate,
            eventsByDate: byDate,
            cancellationsByKey: cancellationsByKey,
            initialScrollOffset: _weekScrollOffset,
            onScrollOffsetChanged: (offset) => _weekScrollOffset = offset,
            onDayTap: _onDayTap,
            onEventTap: (event, day) => _openForm(EventDraft.fromEvent(event)),
          ),
        ),
      ),
    );
  }

  Widget _monthGrid(
    List<DateTime> days,
    DateTime visibleMonth,
    Map<String, List<CalendarEvent>> byDate,
    Map<String, List<PlannerClass>> classesByDate,
    Map<String, CancelledClass> cancellationsByKey,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: days.length,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 7,
          childAspectRatio: 0.62,
          crossAxisSpacing: 3,
          mainAxisSpacing: 3,
        ),
        itemBuilder: (context, i) {
          final day = days[i];
          final inMonth = day.month == visibleMonth.month && day.year == visibleMonth.year;
          final key = formatDateKey(day);
          final academic = getAcademicDay(day);
          final events = byDate[key] ?? const [];
          final classes = _showClasses && academic.hasClasses
              ? (classesByDate[key] ?? const [])
              : const <PlannerClass>[];
          return _DayCell(
            day: day,
            inMonth: inMonth,
            academic: academic,
            events: events,
            classes: classes,
            cancellationsByKey: cancellationsByKey,
            onTap: () => _onDayTap(day),
            onEventTap: (e) => _openForm(EventDraft.fromEvent(e)),
          );
        },
      ),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.inMonth,
    required this.academic,
    required this.events,
    required this.classes,
    required this.cancellationsByKey,
    required this.onTap,
    required this.onEventTap,
  });

  final DateTime day;
  final bool inMonth;
  final AcademicDay academic;
  final List<CalendarEvent> events;
  final List<PlannerClass> classes;
  final Map<String, CancelledClass> cancellationsByKey;
  final VoidCallback onTap;
  final void Function(CalendarEvent) onEventTap;

  Color? get _dayTint {
    final style = AcademicDayColors.forDay(academic);
    switch (academic.type) {
      case AcademicType.holiday:
      case AcademicType.swapped:
      case AcademicType.breakPeriod:
        return style.tint;
      case AcademicType.weekend:
        return T.surfaceSunk;
      default:
        return null;
    }
  }

  ({Color tint, Color ink})? get _academicChipColors {
    final style = AcademicDayColors.forDay(academic);
    switch (academic.type) {
      case AcademicType.holiday:
      case AcademicType.swapped:
      case AcademicType.breakPeriod:
        return (tint: style.tint, ink: style.ink);
      default:
        return null;
    }
  }

  Widget? _academicChip() {
    final label = academicCellLabel(academic);
    final colors = _academicChipColors;
    if (label == null || colors == null) return null;
    return _chip(label, colors.tint, colors.ink, null, maxLines: 2);
  }

  @override
  Widget build(BuildContext context) {
    final isToday = formatDateKey(day) == formatDateKey(DateTime.now());
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(T.rSm),
      child: Container(
        decoration: BoxDecoration(
          color: inMonth ? (_dayTint ?? T.surface) : T.paper2,
          border: Border.all(color: isToday ? T.accent : T.line, width: isToday ? 1.5 : 1),
          borderRadius: BorderRadius.circular(T.rSm),
        ),
        padding: const EdgeInsets.all(3),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('${day.day}',
                    style: AppText.mono(
                        size: T.fs12,
                        color: inMonth ? T.ink : T.ink4,
                        weight: isToday ? FontWeight.w700 : FontWeight.w500)),
              ],
            ),
            const SizedBox(height: 2),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  if (_academicChip() case final tag?) tag,
                  for (final c in classes.take(2)) _classChip(c),
                  for (final e in events.take(3))
                    _chip(
                      e.isPersonal ? e.title : '${e.courseCode}: ${e.title}',
                      e.isPersonal ? T.labTint : T.accentTint,
                      e.isPersonal ? T.labInk : T.accentInk,
                      () => onEventTap(e),
                    ),
                  if (events.length > 3)
                    Text('+${events.length - 3}', style: AppText.sans(size: T.fs10, color: T.ink3)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _classChip(PlannerClass c) {
    final key = cancellationMatchKey(
      date: formatDateKey(day),
      courseCode: c.courseCode,
      kind: c.kind,
      start: c.start,
      end: c.end,
    );
    final cancelled = cancellationsByKey.containsKey(key);
    return _chip(
      cancelled ? '${c.courseCode} (cancelled)' : '${c.kindLabel} ${c.courseCode}',
      cancelled ? T.dangerTint : T.lectureTint,
      cancelled ? T.danger : T.lectureInk,
      null,
    );
  }

  Widget _chip(String text, Color tint, Color ink, VoidCallback? onTap, {int maxLines = 1}) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 2),
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
        decoration: BoxDecoration(
          color: tint,
          borderRadius: BorderRadius.circular(2),
          border: Border.all(color: T.line.withValues(alpha: 0.6)),
        ),
        child: Text(
          text,
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
          style: AppText.sans(size: T.fs10, color: ink, height: 1.2),
        ),
      ),
    );
  }
}

sealed class _DayDialogResult {}

class _DayDialogEdit extends _DayDialogResult {
  _DayDialogEdit(this.event);
  final CalendarEvent event;
}

class _DayDialogAdd extends _DayDialogResult {
  _DayDialogAdd(this.mode);
  final String mode; // shared | personal
}

/// Day tap sheet body: lists classes and events on that date; tap an event to edit.
class _DayEventsSheetBody extends StatefulWidget {
  const _DayEventsSheetBody({
    required this.day,
    required this.academic,
    required this.events,
    required this.classes,
    required this.initialCancellations,
  });

  final DateTime day;
  final AcademicDay academic;
  final List<CalendarEvent> events;
  final List<PlannerClass> classes;
  final Map<String, CancelledClass> initialCancellations;

  @override
  State<_DayEventsSheetBody> createState() => _DayEventsSheetBodyState();
}

class _DayEventsSheetBodyState extends State<_DayEventsSheetBody> {
  late Map<String, CancelledClass> _cancellations;
  String? _busyClassId;

  @override
  void initState() {
    super.initState();
    _cancellations = Map<String, CancelledClass>.from(widget.initialCancellations);
  }

  static ({String title, String subtitle, IconData icon, Color iconColor})? _academicEntry(
    AcademicDay info,
  ) {
    switch (info.type) {
      case AcademicType.holiday:
        final holidayStyle = AcademicDayColors.forType(AcademicType.holiday);
        return (
          title: info.name ?? 'Holiday',
          subtitle: 'Institute holiday · No classes',
          icon: Icons.event_busy_outlined,
          iconColor: holidayStyle.ink,
        );
      case AcademicType.swapped:
        final swapStyle = AcademicDayColors.forType(AcademicType.swapped);
        return (
          title: 'Timetable swap',
          subtitle: describeAcademicDay(info),
          icon: Icons.swap_horiz,
          iconColor: swapStyle.ink,
        );
      case AcademicType.breakPeriod:
        return (
          title: info.name ?? 'No classes',
          subtitle: 'No regular classes scheduled',
          icon: isExamPeriod(info.name) ? Icons.quiz_outlined : Icons.beach_access_outlined,
          iconColor: isExamPeriod(info.name) ? T.danger : T.ink3,
        );
      case AcademicType.beforeTerm:
      case AcademicType.afterTerm:
        return (
          title: info.type == AcademicType.beforeTerm ? 'Before term' : 'After term',
          subtitle: describeAcademicDay(info),
          icon: Icons.info_outline,
          iconColor: T.ink3,
        );
      default:
        return null;
    }
  }

  void _addSectionDivider(List<Widget> items) {
    if (items.isEmpty) return;
    items.add(const SizedBox(height: 12));
    items.add(const Divider(height: 1));
    items.add(const SizedBox(height: 8));
  }

  static String _classKindLabel(String kind) {
    switch (kind) {
      case 'lecture':
        return 'Lecture';
      case 'tutorial':
        return 'Tutorial';
      case 'lab':
        return 'Lab';
      default:
        return kind;
    }
  }

  static String _classTimeRange(PlannerClass c) {
    String fmt(String hhmm) {
      if (hhmm.length != 4) return hhmm;
      return '${hhmm.substring(0, 2)}:${hhmm.substring(2)}';
    }

    return '${fmt(c.start)} – ${fmt(c.end)}';
  }

  Future<void> _toggleCancel(PlannerClass c) async {
    final auth = context.read<AuthProvider>();
    if (!auth.isLoggedIn) {
      final opened = await auth.startBrowserLogin();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            opened
                ? 'Sign in with IITD to cancel a class, then return here.'
                : 'Could not open the browser.',
          ),
        ),
      );
      return;
    }
    final dateKey = formatDateKey(widget.day);
    final matchKey = cancellationMatchKey(
      date: dateKey,
      courseCode: c.courseCode,
      kind: c.kind,
      start: c.start,
      end: c.end,
    );
    final existing = _cancellations[matchKey];
    setState(() => _busyClassId = c.id);
    try {
      final api = context.read<CancelledClassesApi>();
      if (existing != null) {
        await api.removeCancelledClass(existing.id);
        if (!mounted) return;
        setState(() => _cancellations.remove(matchKey));
      } else {
        final created = await api.createCancelledClass({
          'courseCode': c.courseCode,
          'date': dateKey,
          'kind': c.kind,
          'start': c.start,
          'end': c.end,
        });
        if (!mounted) return;
        setState(() => _cancellations[matchKey] = created);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e is ApiException ? e.message : 'Could not update class cancellation',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busyClassId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reminderStore = context.watch<ReminderStore>();
    final leadMinutes = reminderStore.minutesBefore;
    final items = <Widget>[];
    final day = widget.day;
    final academic = widget.academic;
    final classes = widget.classes;
    final events = widget.events;

    if (showAcademicInDayDialog(academic)) {
      final entry = _academicEntry(academic);
      if (entry != null) {
        items.add(Text(
          'Institute calendar',
          style: AppText.sans(size: T.fs12, color: T.ink3, weight: FontWeight.w600),
        ));
        items.add(const SizedBox(height: 4));
        items.add(
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(entry.icon, color: entry.iconColor, size: 22),
            title: Text(
              entry.title,
              style: AppText.sans(weight: FontWeight.w600, size: T.fs14),
            ),
            subtitle: Text(
              entry.subtitle,
              style: AppText.sans(size: T.fs12, color: T.ink3),
            ),
          ),
        );
      }
    }

    if (classes.isNotEmpty) {
      _addSectionDivider(items);
      items.add(Text('Classes', style: AppText.sans(size: T.fs12, color: T.ink3, weight: FontWeight.w600)));
      items.add(const SizedBox(height: 4));
      for (final c in classes) {
        final dateKey = formatDateKey(day);
        final rKey = classReminderKey(dateKey, c);
        final matchKey = cancellationMatchKey(
          date: dateKey,
          courseCode: c.courseCode,
          kind: c.kind,
          start: c.start,
          end: c.end,
        );
        final cancellation = _cancellations[matchKey];
        final cancelled = cancellation != null;
        final cancelledBy =
            cancelled ? formatEventActor(cancellation.createdBy) : null;
        final busy = _busyClassId == c.id;
        items.add(
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              cancelled ? Icons.event_busy_outlined : Icons.schedule_outlined,
              color: cancelled ? T.danger : T.lectureInk,
              size: 22,
            ),
            title: Text(
              cancelled ? '${c.courseCode} (cancelled)' : c.courseCode,
              style: AppText.mono(
                weight: FontWeight.w600,
                size: T.fs14,
                color: cancelled ? T.danger : null,
              ),
            ),
            subtitle: Text(
              [
                _classKindLabel(c.kind),
                _classTimeRange(c),
                if (c.location.trim().isNotEmpty) c.location.trim(),
                if (cancelledBy != null) 'Cancelled by ${cancelledBy.who}',
                if (cancelled) 'Any signed-in student can undo',
              ].join(' · '),
              style: AppText.sans(
                size: T.fs12,
                color: cancelled ? T.danger : T.ink3,
              ),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: busy ? null : () => _toggleCancel(c),
                  child: Text(
                    busy
                        ? '…'
                        : cancelled
                            ? 'Undo cancel'
                            : 'Cancel class',
                    style: AppText.sans(
                      size: T.fs12,
                      color: cancelled ? T.ink3 : T.danger,
                      weight: FontWeight.w600,
                    ),
                  ),
                ),
                ReminderToggle(
                  reminderKey: rKey,
                  canEnable: canRemindClass(c, day, leadMinutes),
                  onToggle: () => context.read<ReminderStore>().toggleClass(c, day),
                ),
              ],
            ),
          ),
        );
      }
    }

    if (events.isNotEmpty) {
      _addSectionDivider(items);
      items.add(Text('Events', style: AppText.sans(size: T.fs12, color: T.ink3, weight: FontWeight.w600)));
      items.add(const SizedBox(height: 4));
      for (var i = 0; i < events.length; i++) {
        final e = events[i];
        final schedule = formatEventSchedule(e);
        final typeLabel = kEventTypeLabels[e.type] ?? e.type;
        if (i > 0) items.add(const Divider(height: 1));
        final eKey = eventReminderKey(e);
        final addedBy = !e.isPersonal ? formatEventActor(e.createdBy) : null;
        items.add(
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              e.isPersonal ? Icons.person_outline : Icons.school_outlined,
              color: e.isPersonal ? T.labInk : T.accentInk,
              size: 22,
            ),
            title: Text(
              e.title,
              style: AppText.sans(weight: FontWeight.w600, size: T.fs14),
            ),
            subtitle: Text(
              [
                if (!e.isPersonal && (e.courseCode?.isNotEmpty ?? false)) e.courseCode!,
                typeLabel,
                if (schedule.isNotEmpty) schedule,
                if (addedBy != null) 'Added by ${addedBy.who}',
              ].join(' · '),
              style: AppText.sans(size: T.fs12, color: T.ink3),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ReminderToggle(
                  reminderKey: eKey,
                  canEnable: canRemindEvent(e, leadMinutes),
                  tooltipDisabled: 'All-day / EOD events have no start-time reminder',
                  onToggle: () => context.read<ReminderStore>().toggleEvent(e),
                ),
                Icon(Icons.chevron_right, size: 20, color: T.ink4),
              ],
            ),
            onTap: () => Navigator.pop(context, _DayDialogEdit(e)),
          ),
        );
      }
    }

    if (items.isEmpty) {
      items.add(Text(
        classes.isEmpty && events.isEmpty
            ? (academic.hasClasses
                ? 'Nothing scheduled on this day.'
                : 'Your calendar is clear.')
            : 'Nothing scheduled on this day.',
        style: AppText.sans(size: T.fs14, color: T.ink3),
      ));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: items,
    );
  }
}
