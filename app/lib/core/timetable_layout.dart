/// Shared layout constants for weekly timetable grids (plan, room, calendar).
/// Mirrors `--tt-*` tokens in [src/components/Timetable/Timetable.css] and
/// [src/components/Calendar/CalendarWeekGrid.css].
class TimetableLayout {
  TimetableLayout._();

  // Plan / room grids (academic hours only).
  static const int startHour = 7;
  static const int endHour = 21;
  static const double rowHeight = 58;
  static const double railWidth = 40;
  static const double headerHeight = 26;
  static const double blockInset = 1.5;

  // Calendar week grid (full 24 hours, opened scrolled to 07:00).
  static const int calendarStartHour = 0;
  static const int calendarEndHour = 24;
  static const int calendarFocusHour = 7;
  static const int calendarLateQuietHour = 22;
  static const double calendarRowHeight = 52;

  static int get hourCount => endHour - startHour;

  static double get plotHeight => hourCount * rowHeight;

  static int get calendarHourCount => calendarEndHour - calendarStartHour;

  static double get calendarPlotHeight =>
      calendarHourCount * calendarRowHeight;

  static double get calendarDefaultScrollOffset =>
      ((calendarFocusHour - 0.25) * calendarRowHeight)
          .clamp(0.0, calendarPlotHeight);

  /// Scroll offset that places [hour] roughly 35% down from the top of the
  /// calendar plot viewport, clamped to valid scroll bounds.
  static double calendarScrollOffsetForHour(
    double hour, {
    required double viewportHeight,
  }) {
    final visibleHeight = viewportHeight.clamp(0.0, calendarPlotHeight);
    final maxScroll = (calendarPlotHeight - visibleHeight).clamp(0.0, calendarPlotHeight);
    final target = (hour * calendarRowHeight) - (visibleHeight * 0.35);
    return target.clamp(0.0, maxScroll);
  }

  static double lineTopForHour(
    int hour, {
    int baseStartHour = startHour,
    double cellHeight = rowHeight,
  }) =>
      (hour - baseStartHour) * cellHeight;

  static double toDecimalHour(String hhmm) {
    final hour = int.parse(hhmm.substring(0, 2));
    final minute = int.parse(hhmm.substring(2, 4));
    return hour + minute / 60.0;
  }

  static double hourOffset(String start, {int baseStartHour = startHour}) =>
      toDecimalHour(start) - baseStartHour;

  static double durationHours(String start, String end) =>
      toDecimalHour(end) - toDecimalHour(start);

  /// Top edge of a timed block — aligned to hour gridlines (no vertical inset).
  static double blockTop(
    String start, {
    int baseStartHour = startHour,
    double cellHeight = rowHeight,
  }) =>
      hourOffset(start, baseStartHour: baseStartHour) * cellHeight;

  /// Height of a timed block spanning [start]–[end].
  static double blockHeight(
    String start,
    String end, {
    double cellHeight = rowHeight,
  }) =>
      durationHours(start, end) * cellHeight;
}
