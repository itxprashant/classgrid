import '../models/cancelled_class.dart';
import 'api_client.dart';

class CancelledClassesApi {
  CancelledClassesApi(this._client);
  final ApiClient _client;

  /// `GET /api/cancelled-classes?from=&to=&courses=`
  Future<List<CancelledClass>> fetchCancelledClasses({
    required String from,
    required String to,
    required List<String> courses,
  }) async {
    final query = <String, dynamic>{'from': from, 'to': to};
    final unique = courses.where((c) => c.isNotEmpty).toSet().toList();
    if (unique.isNotEmpty) query['courses'] = unique.join(',');
    final data = await _client.requestJson('/api/cancelled-classes', query: query);
    final raw = data['cancellations'];
    if (raw is List) {
      return raw
          .whereType<Map>()
          .map((e) => CancelledClass.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }
    return const [];
  }

  Future<CancelledClass> createCancelledClass(Map<String, dynamic> payload) async {
    final data = await _client.requestJson(
      '/api/cancelled-classes',
      method: 'POST',
      body: payload,
    );
    return CancelledClass.fromJson(
      Map<String, dynamic>.from(data['cancellation'] as Map),
    );
  }

  Future<void> removeCancelledClass(String id) async {
    await _client.requestJson(
      '/api/cancelled-classes/${Uri.encodeComponent(id)}',
      method: 'DELETE',
    );
  }
}
