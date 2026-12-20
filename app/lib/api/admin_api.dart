import 'api_client.dart';

/// Admin panel REST wrappers (`/api/admin/*`). Requires allowlisted kerberos.
class AdminApi {
  AdminApi(this._client);
  final ApiClient _client;

  Future<bool> checkAdmin() async {
    try {
      await _client.requestJson('/api/admin/me');
      return true;
    } on ApiException catch (e) {
      if (e.status == 401 || e.status == 403 || e.code == 'not_admin') {
        return false;
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>> fetchSummary() {
    return _client.requestJson('/api/admin/summary');
  }

  Future<Map<String, dynamic>> fetchUsers({
    int limit = 50,
    int offset = 0,
    String client = '',
    String q = '',
  }) {
    return _client.requestJson(
      '/api/admin/users',
      query: {
        'limit': limit,
        'offset': offset,
        if (client.isNotEmpty) 'client': client,
        if (q.isNotEmpty) 'q': q,
      },
    );
  }

  Future<Map<String, dynamic>> fetchFeedback({
    int limit = 40,
    int offset = 0,
    String status = 'open',
    String category = '',
  }) {
    return _client.requestJson(
      '/api/admin/feedback',
      query: {
        'limit': limit,
        'offset': offset,
        'status': status,
        if (category.isNotEmpty) 'category': category,
      },
    );
  }

  Future<Map<String, dynamic>> patchFeedback(String id, String status) {
    return _client.requestJson(
      '/api/admin/feedback/${Uri.encodeComponent(id)}',
      method: 'PATCH',
      body: {'status': status},
    );
  }

  Future<Map<String, dynamic>> fetchFeedbackEmailDraft(String id) {
    return _client.requestJson(
      '/api/admin/feedback/${Uri.encodeComponent(id)}/email-draft',
    );
  }

  Future<Map<String, dynamic>> sendFeedbackEmail(
    String id, {
    required String to,
    required String subject,
    required String body,
  }) {
    return _client.requestJson(
      '/api/admin/feedback/${Uri.encodeComponent(id)}/email',
      method: 'POST',
      body: {'to': to, 'subject': subject, 'body': body},
    );
  }

  Future<Map<String, dynamic>> fetchReports({
    int limit = 30,
    int offset = 0,
    String status = 'open',
  }) {
    return _client.requestJson(
      '/api/admin/reports',
      query: {
        'limit': limit,
        'offset': offset,
        'status': status,
      },
    );
  }

  Future<Map<String, dynamic>> patchReport(String id, String status) {
    return _client.requestJson(
      '/api/admin/reports/${Uri.encodeComponent(id)}',
      method: 'PATCH',
      body: {'status': status},
    );
  }

  Future<Map<String, dynamic>> fetchReportEmailDraft(String id) {
    return _client.requestJson(
      '/api/admin/reports/${Uri.encodeComponent(id)}/email-draft',
    );
  }

  Future<Map<String, dynamic>> sendReportEmail(
    String id, {
    required String to,
    required String subject,
    required String body,
  }) {
    return _client.requestJson(
      '/api/admin/reports/${Uri.encodeComponent(id)}/email',
      method: 'POST',
      body: {'to': to, 'subject': subject, 'body': body},
    );
  }

  Future<Map<String, dynamic>> fetchAuditLog({
    int limit = 40,
    int offset = 0,
    String action = '',
    String targetKind = '',
    String since = '',
    String actorKerberos = '',
  }) {
    return _client.requestJson(
      '/api/admin/audit-log',
      query: {
        'limit': limit,
        'offset': offset,
        if (action.isNotEmpty) 'action': action,
        if (targetKind.isNotEmpty) 'targetKind': targetKind,
        if (since.isNotEmpty) 'since': since,
        if (actorKerberos.isNotEmpty) 'actorKerberos': actorKerberos,
      },
    );
  }

  Future<Map<String, dynamic>> fetchEmailTemplate(String name) {
    return _client.requestJson(
      '/api/admin/email-templates/${Uri.encodeComponent(name)}',
    );
  }

  Future<Map<String, dynamic>> putEmailTemplate(String name, String body) {
    return _client.requestJson(
      '/api/admin/email-templates/${Uri.encodeComponent(name)}',
      method: 'PUT',
      body: {'body': body},
    );
  }

  Future<Map<String, dynamic>> deleteCourseEvent(String id) {
    return _client.requestJson(
      '/api/admin/content/course-events/${Uri.encodeComponent(id)}',
      method: 'DELETE',
    );
  }

  Future<Map<String, dynamic>> deleteOccupiedRoom(String id) {
    return _client.requestJson(
      '/api/admin/content/occupied-rooms/${Uri.encodeComponent(id)}',
      method: 'DELETE',
    );
  }

  Future<Map<String, dynamic>> deleteCoursePolicy(
    String semesterCode,
    String courseCode,
  ) {
    final sem = Uri.encodeComponent(semesterCode);
    final code = Uri.encodeComponent(courseCode);
    return _client.requestJson(
      '/api/admin/content/course-policies/$sem/$code',
      method: 'DELETE',
    );
  }

  Future<Map<String, dynamic>> sendPush({
    required String title,
    required String body,
    required String audience,
  }) {
    return _client.requestJson(
      '/api/admin/push',
      method: 'POST',
      body: {
        'title': title,
        'body': body,
        'audience': audience,
      },
    );
  }
}

String adminErrorMessage(Object? codeOrError) {
  final code = codeOrError is ApiException
      ? (codeOrError.code ?? codeOrError.message)
      : codeOrError?.toString();
  switch (code) {
    case 'not_authenticated':
      return 'Sign in with IITD OAuth to continue.';
    case 'not_admin':
      return 'Your account does not have admin access.';
    case 'database_unavailable':
      return 'Database temporarily unavailable.';
    case 'not_found':
      return 'That item could not be found.';
    case 'invalid_since':
      return 'Invalid date filter.';
    case 'invalid_actor':
      return 'Enter a valid kerberos id for the actor filter.';
    case 'fcm_unconfigured':
      return 'FCM is not configured on the server.';
    case 'invalid_title':
      return 'Enter a title (max 120 characters).';
    case 'invalid_body':
      return 'Enter a message body.';
    case 'invalid_audience':
      return 'Choose a valid audience.';
    case 'mail_unconfigured':
      return 'Email is not configured on the server.';
    case 'mail_send_failed':
      return 'Could not send the email. Try again.';
    case 'no_recipient':
      return 'No recipient email (need kerberos or reporter email).';
    case 'invalid_recipient':
      return 'Enter a valid recipient email address.';
    case 'invalid_subject':
      return 'Enter a subject (max 200 characters).';
    case 'invalid_template':
      return 'Template cannot be empty.';
    default:
      return 'Something went wrong. Try again.';
  }
}
