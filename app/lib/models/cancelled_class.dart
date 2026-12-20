import 'actor.dart';

/// Shared cancellation of one planner session on a calendar date.
class CancelledClass {
  final String id;
  final String courseCode;
  final String date;
  final String kind;
  final String start;
  final String end;
  final String note;
  final Actor? createdBy;

  const CancelledClass({
    required this.id,
    required this.courseCode,
    required this.date,
    required this.kind,
    required this.start,
    required this.end,
    this.note = '',
    this.createdBy,
  });

  factory CancelledClass.fromJson(Map<String, dynamic> json) {
    Actor? createdBy;
    final raw = json['createdBy'];
    if (raw is Map) {
      createdBy = Actor.fromJson(Map<String, dynamic>.from(raw));
    }
    return CancelledClass(
      id: (json['id'] ?? '').toString(),
      courseCode: (json['courseCode'] ?? '').toString(),
      date: (json['date'] ?? '').toString(),
      kind: (json['kind'] ?? '').toString(),
      start: (json['start'] ?? '').toString(),
      end: (json['end'] ?? '').toString(),
      note: (json['note'] ?? '').toString(),
      createdBy: createdBy,
    );
  }

  /// Stable key matching [cancellationMatchKey] on the web.
  String get matchKey => cancellationMatchKey(
        date: date,
        courseCode: courseCode,
        kind: kind,
        start: start,
        end: end,
      );
}

String cancellationMatchKey({
  required String date,
  required String courseCode,
  required String kind,
  required String start,
  required String end,
}) =>
    [
      date,
      courseCode.toUpperCase(),
      kind,
      start,
      end,
    ].join('|');

Map<String, CancelledClass> indexCancellations(Iterable<CancelledClass> list) {
  final map = <String, CancelledClass>{};
  for (final c in list) {
    map[c.matchKey] = c;
  }
  return map;
}
