import 'package:intl/intl.dart';

import '../../theme/tokens.dart';
import '../../widgets/common.dart';

const adminStatuses = [
  ('open', 'Open'),
  ('reviewed', 'Reviewed'),
  ('dismissed', 'Dismissed'),
  ('actioned', 'Actioned'),
];

const adminFeedbackCategories = [
  ('', 'All categories'),
  ('feature', 'Feature'),
  ('improvement', 'Improvement'),
  ('bug', 'Bug'),
  ('other', 'Other'),
];

String formatAdminDate(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  try {
    return DateFormat.yMMMd().add_jm().format(DateTime.parse(iso).toLocal());
  } catch (_) {
    return iso;
  }
}

String formatClient(String? client) {
  if (client == 'web') return 'Web';
  if (client == 'android') return 'App';
  return client ?? '—';
}

Pill statusPill(String status) {
  switch (status) {
    case 'open':
      return Pill(status, tint: T.accentTint, edge: T.accentEdge, ink: T.accentInk);
    case 'actioned':
      return Pill(status, tint: T.successTint, edge: T.successEdge, ink: T.successInk);
    case 'dismissed':
    case 'reviewed':
      return Pill(status, tint: T.paper2, edge: T.line, ink: T.ink3);
    default:
      return Pill(status);
  }
}

String formatAuditActor(Map<String, dynamic> entry) {
  final kerberos = (entry['actorKerberos'] as String?)?.trim() ?? '';
  final name = (entry['actorName'] as String?)?.trim() ?? '';
  if (name.isNotEmpty &&
      kerberos.isNotEmpty &&
      name.toLowerCase() != kerberos.toLowerCase()) {
    return '$name ($kerberos)';
  }
  if (name.isNotEmpty) return name;
  if (kerberos.isNotEmpty) return kerberos;
  return '—';
}

String formatAuditAction(String? id) {
  const labels = {
    'course_event.created': 'Course event created',
    'course_event.updated': 'Course event updated',
    'course_event.deleted': 'Course event deleted',
    'cancelled_class.created': 'Class cancelled',
    'cancelled_class.deleted': 'Class cancellation removed',
    'personal_event.created': 'Personal event created',
    'personal_event.updated': 'Personal event updated',
    'personal_event.deleted': 'Personal event deleted',
    'occupied_room.marked': 'Room marked occupied',
    'occupied_room.unmarked': 'Room marking removed',
    'course_policy.upserted': 'Course policy saved',
    'feedback.submitted': 'Feedback submitted',
    'content_report.filed': 'Content report filed',
    'admin.report.reviewed': 'Report reviewed',
    'admin.feedback.reviewed': 'Feedback reviewed',
    'admin.feedback.emailed': 'Feedback email sent',
    'admin.report.emailed': 'Report email sent',
    'admin.email_template.updated': 'Email template updated',
    'admin.course_event.deleted': 'Admin deleted course event',
    'admin.occupied_room.deleted': 'Admin deleted room marking',
    'admin.course_policy.deleted': 'Admin deleted course policy',
    'admin.push_sent': 'Push sent',
    'auth.login': 'Login',
    'auth.logout': 'Logout',
  };
  return labels[id] ?? id ?? '—';
}

String auditSummary(Map<String, dynamic> entry) {
  final meta = entry['metadata'];
  if (meta is! Map) return formatAuditAction(entry['action'] as String?);
  final map = Map<String, dynamic>.from(meta);
  final from = map['fromStatus'];
  final to = map['toStatus'];
  if (from != null && to != null) return '$from → $to';
  final course = map['courseCode'];
  final title = map['title'];
  if (course != null && title != null) return '$course · $title';
  if (map['to'] != null) return map['to'].toString();
  if (map['subject'] != null) return map['subject'].toString();
  if (map['room'] != null) return map['room'].toString();
  if (map['category'] != null) return map['category'].toString();
  final msg = map['messagePreview'] ?? map['message'];
  if (msg != null) {
    final s = msg.toString();
    return s.length > 80 ? '${s.substring(0, 80)}…' : s;
  }
  return formatAuditAction(entry['action'] as String?);
}

String reportContextLabel(Map<String, dynamic>? snapshot, String fallback) {
  if (snapshot == null) return fallback;
  final kind = snapshot['kind'] as String? ?? fallback;
  if (kind == 'course_event') {
    return [
      snapshot['courseCode'],
      snapshot['title'],
      snapshot['date'],
    ].whereType<String>().where((s) => s.isNotEmpty).join(' · ');
  }
  if (kind == 'course_policy') {
    final code = snapshot['courseCode'] as String?;
    return code != null ? '$code · course policy' : fallback;
  }
  if (kind == 'occupied_room') {
    return [
      snapshot['room'],
      snapshot['date'],
    ].whereType<String>().where((s) => s.isNotEmpty).join(' · ');
  }
  if (kind == 'other') {
    return (snapshot['label'] as String?) ??
        (snapshot['pageContext'] as String?) ??
        fallback;
  }
  return fallback;
}
